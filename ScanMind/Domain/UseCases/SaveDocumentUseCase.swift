import Foundation
import OSLog

/// 保存扫描文档所需的输入。
///
/// 调用方可以传入确认页删除、重排后的页面列表；如果不传，则使用扫描结果中的原始页面顺序。
struct SaveDocumentInput {
    let documentID: UUID
    let source: DocumentSource
    let capturedAt: Date
    let pages: [ScannedPage]
    let title: String?
    let classificationResult: DocumentClassificationResult?

    /// 从扫描结果创建保存输入。
    ///
    /// - Parameters:
    ///   - scanResult: 扫描或相册导入得到的临时结果。
    ///   - pages: 确认页调整后的页面；为 `nil` 时使用 `scanResult.pages`。
    ///   - title: 用户可读标题；为空时由用例生成默认标题。
    ///   - classificationResult: 用户确认后的自动分类结果；为空时按旧流程保存为“其他”。
    init(
        scanResult: ScanCaptureResult,
        pages: [ScannedPage]? = nil,
        title: String? = nil,
        classificationResult: DocumentClassificationResult? = nil
    ) {
        self.documentID = scanResult.id
        self.source = scanResult.source
        self.capturedAt = scanResult.capturedAt
        self.pages = pages ?? scanResult.pages
        self.title = title
        self.classificationResult = classificationResult
    }
}

/// 扫描文档保存用例。
///
/// 该用例把临时扫描结果事务化保存为：永久原图、PDF、缩略图和 SwiftData 文档记录。
/// 任一步失败都会删除本次文档目录，避免文件系统留下不完整内容。
@MainActor
struct SaveDocumentUseCase {
    private let repository: DocumentRepository
    private let fileStore: FileStore
    private let pdfGenerator: PDFGenerator
    private let thumbnailGenerator: DocumentThumbnailGenerator
    private let ocrQueueManager: OCRQueueManager?
    private let ocrConfiguration: OCRConfiguration
    private let now: () -> Date

    /// 创建保存用例。
    ///
    /// - Parameters:
    ///   - repository: 文档元数据仓储，负责 SwiftData 写入。
    ///   - fileStore: 永久文件存储，负责原图、PDF 和缩略图路径规则。
    ///   - pdfGenerator: 多图合成 PDF 服务。
    ///   - thumbnailGenerator: 首页封面缩略图生成服务。
    ///   - ocrQueueManager: OCR 队列管理器；为 `nil` 时只保存文档，不自动识别。
    ///   - ocrConfiguration: 自动 OCR 使用的识别配置。
    ///   - now: 当前时间提供者，便于后续测试固定时间。
    init(
        repository: DocumentRepository,
        fileStore: FileStore,
        pdfGenerator: PDFGenerator = PDFGenerator(),
        thumbnailGenerator: DocumentThumbnailGenerator = DocumentThumbnailGenerator(),
        ocrQueueManager: OCRQueueManager? = nil,
        ocrConfiguration: OCRConfiguration = OCRConfiguration(),
        now: @escaping () -> Date = Date.init
    ) {
        self.repository = repository
        self.fileStore = fileStore
        self.pdfGenerator = pdfGenerator
        self.thumbnailGenerator = thumbnailGenerator
        self.ocrQueueManager = ocrQueueManager
        self.ocrConfiguration = ocrConfiguration
        self.now = now
    }

    /// 执行保存事务。
    ///
    /// - Parameter input: 扫描结果及确认页最终页面顺序。
    /// - Returns: 已持久化的文档模型。
    /// - Throws: 页面为空、文件复制、PDF 生成、缩略图生成或数据库保存失败时抛出对应错误。
    @discardableResult
    func execute(input: SaveDocumentInput) throws -> ScanDocument {
        let orderedPages = input.pages.sorted { $0.pageIndex < $1.pageIndex }
        guard !orderedPages.isEmpty else {
            throw SaveDocumentError.emptyPages
        }

        do {
            let permanentPages = try saveOriginalPages(orderedPages, documentID: input.documentID)
            let pdfPath = try savePDF(from: permanentPages, documentID: input.documentID)
            let thumbnailPath = try saveThumbnail(from: permanentPages, documentID: input.documentID)
            let document = makeDocument(
                input: input,
                pages: permanentPages,
                pdfPath: pdfPath,
                thumbnailPath: thumbnailPath
            )

            let savedDocument = try repository.create(document)
            triggerAutomaticOCRIfNeeded(for: savedDocument)
            return savedDocument
        } catch {
            // 保存链路跨文件系统和数据库；任一步失败都清理本次文档目录，避免残留半成品文件。
            try? fileStore.deleteDocumentDirectory(documentID: input.documentID)
            throw error
        }
    }

    /// 保存成功后异步触发 OCR。
    ///
    /// OCR 是保存后的后台增强能力，失败不应回滚已经成功保存的 PDF、缩略图和文档记录。
    private func triggerAutomaticOCRIfNeeded(for document: ScanDocument) {
        guard let ocrQueueManager else { return }

        Task { @MainActor in
            await runAutomaticOCR(for: document, queueManager: ocrQueueManager)
        }
    }

    /// 执行自动 OCR 并把结果写回 SwiftData 文档。
    ///
    /// 副作用：更新文档处理状态、每页 OCR 状态、每页识别文本、文本块关系以及文档聚合全文。
    private func runAutomaticOCR(for document: ScanDocument, queueManager: OCRQueueManager) async {
        let orderedPages = document.pages.sorted { $0.pageIndex < $1.pageIndex }
        guard !orderedPages.isEmpty else { return }

        markOCRProcessing(document: document, pages: orderedPages)
        let inputPages = makeOCRInputPages(from: orderedPages)

        do {
            try repository.save()
        } catch {
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            AppLogger.ocr.error(
                "自动 OCR 状态保存失败，documentID: \(document.id.uuidString, privacy: .public), error: \(safeDetail, privacy: .public)"
            )
            return
        }

        guard !inputPages.isEmpty else {
            markOCRFailed(document: document, pages: orderedPages)
            persistAutomaticOCRFailureState(for: document)
            return
        }

        do {
            let results = try await queueManager.recognizeText(in: inputPages, configuration: ocrConfiguration)
            applyOCRResults(results, to: orderedPages, document: document)
            applyAutomaticClassificationIfNeeded(to: document)
            try repository.save()
            AppLogger.ocr.info(
                "自动 OCR 完成，documentID: \(document.id.uuidString, privacy: .public), pageCount: \(orderedPages.count, privacy: .public)"
            )
        } catch {
            markOCRFailed(document: document, pages: orderedPages)
            persistAutomaticOCRFailureState(for: document)
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            AppLogger.ocr.error(
                "自动 OCR 失败，documentID: \(document.id.uuidString, privacy: .public), error: \(safeDetail, privacy: .public)"
            )
        }
    }

    /// 把文档与可识别页面标记为识别中。
    private func markOCRProcessing(document: ScanDocument, pages: [ScanPage]) {
        document.status = .recognizing
        document.touch()

        for page in pages {
            page.ocrStatus = .processing
        }
    }

    /// 创建 OCR 输入，并将缺失图片地址的页面直接标记为失败。
    ///
    /// 页面 URL 来自保存后的永久目录；如果 URL 无法解析，继续处理其他页面，避免单个坏页阻断整份文档。
    private func makeOCRInputPages(from pages: [ScanPage]) -> [OCRInputPage] {
        pages.compactMap { page in
            guard let imageURL = page.processedImageURL ?? page.imageURL else {
                page.ocrStatus = .failed
                return nil
            }

            return OCRInputPage(id: page.id, imageURL: imageURL, pageIndex: page.pageIndex)
        }
    }

    /// 将 OCR 结果写回页面，并刷新文档聚合全文。
    private func applyOCRResults(_ results: [OCRResult], to pages: [ScanPage], document: ScanDocument) {
        let resultsByPageID = Dictionary(uniqueKeysWithValues: results.map { ($0.pageID, $0) })

        for page in pages {
            if let result = resultsByPageID[page.id] {
                page.applyOCRResult(result)
            } else if page.ocrStatus == .processing {
                // 队列未返回结果通常意味着该页被取消或输入缺失，保留失败状态供后续重试任务使用。
                page.ocrStatus = .failed
            }
        }

        document.ocrText = pages
            .sorted { $0.pageIndex < $1.pageIndex }
            .compactMap(\.recognizedText)
            .joined(separator: "\n")
        document.status = pages.allSatisfy { $0.ocrStatus == .done } ? .completed : .failed
        document.touch()
        document.markNeedsCloudSync()
    }

    /// OCR 完成后用本地规则补充分类、标题和标签。
    ///
    /// 用户在确认页已经明确选择分类时不再覆盖，只在默认“其他”且没有标签时自动增强，避免后台任务改写用户意图。
    private func applyAutomaticClassificationIfNeeded(to document: ScanDocument) {
        guard
            document.categoryId == DocumentCategoryCatalog.fallbackCategoryID,
            document.fullTextPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
            document.tags.isEmpty
        else { return }

        let input = DocumentClassificationInput(
            title: document.title,
            ocrText: document.fullTextPreview,
            createdAt: document.createdAt,
            source: document.source
        )
        let result = KeywordRuleClassifier().classify(input)
        applyClassification(result, to: document)
        AppLogger.classification.info(
            "OCR 后自动分类完成，documentID: \(document.id.uuidString, privacy: .public), category: \(result.categoryID, privacy: .public)"
        )
    }

    /// 将仍在处理中的页面标记为失败。
    private func markOCRFailed(document: ScanDocument, pages: [ScanPage]) {
        for page in pages where page.ocrStatus == .processing {
            page.ocrStatus = .failed
        }

        document.status = .failed
        document.touch()
        document.markNeedsCloudSync()
    }

    /// 尽力保存 OCR 失败状态；失败只记录日志，不再向保存流程抛出。
    private func persistAutomaticOCRFailureState(for document: ScanDocument) {
        do {
            try repository.save()
        } catch {
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            AppLogger.ocr.error(
                "自动 OCR 失败状态保存失败，documentID: \(document.id.uuidString, privacy: .public), error: \(safeDetail, privacy: .public)"
            )
        }
    }

    /// 将确认后的页面复制到 `{docID}/original/`，返回指向永久目录的新页面列表。
    private func saveOriginalPages(_ pages: [ScannedPage], documentID: UUID) throws -> [ScannedPage] {
        try pages.enumerated().map { index, page in
            let originalPath = try fileStore.copyFile(
                from: page.imageURL,
                documentID: documentID,
                kind: .original,
                fileName: permanentPageFileName(pageIndex: index, sourceURL: page.imageURL)
            )
            let permanentOriginalURL = fileStore.url(for: originalPath)

            let permanentProcessedURL: URL?
            if let processedImageURL = page.processedImageURL {
                let processedPath = try fileStore.copyFile(
                    from: processedImageURL,
                    documentID: documentID,
                    kind: .original,
                    fileName: permanentPageFileName(pageIndex: index, sourceURL: processedImageURL, suffix: "processed")
                )
                permanentProcessedURL = fileStore.url(for: processedPath)
            } else {
                permanentProcessedURL = nil
            }

            return ScannedPage(
                id: page.id,
                imageURL: permanentOriginalURL,
                processedImageURL: permanentProcessedURL,
                metadata: page.metadata,
                pageIndex: index
            )
        }
    }

    /// 生成 PDF 并保存到 `{docID}/pdf/document.pdf`。
    private func savePDF(from pages: [ScannedPage], documentID: UUID) throws -> String {
        let pdfPages = pages.map { page in
            PDFGenerator.Page(imageURL: page.processedImageURL ?? page.imageURL)
        }
        let pdfData = try pdfGenerator.generate(from: pdfPages)

        return try fileStore.save(
            pdfData,
            documentID: documentID,
            kind: .pdf,
            fileName: "document.pdf"
        )
    }

    /// 生成首页缩略图并保存到 `{docID}/thumb/thumbnail.jpg`。
    private func saveThumbnail(from pages: [ScannedPage], documentID: UUID) throws -> String {
        guard let firstPage = pages.first else { throw SaveDocumentError.emptyPages }
        let thumbnailSourceURL = firstPage.processedImageURL ?? firstPage.imageURL
        let thumbnailData = try thumbnailGenerator.makeImageThumbnailData(from: thumbnailSourceURL)

        return try fileStore.save(
            thumbnailData,
            documentID: documentID,
            kind: .thumb,
            fileName: "thumbnail.jpg"
        )
    }

    /// 创建 SwiftData 文档模型，并把永久页面挂到级联关系中。
    private func makeDocument(
        input: SaveDocumentInput,
        pages: [ScannedPage],
        pdfPath: String,
        thumbnailPath: String
    ) -> ScanDocument {
        let createdAt = input.capturedAt
        let document = ScanDocument(
            id: input.documentID,
            title: normalizedTitle(input.title, classificationResult: input.classificationResult, source: input.source, capturedAt: input.capturedAt),
            source: input.source,
            categoryId: input.classificationResult?.categoryID ?? DocumentCategoryCatalog.fallbackCategoryID,
            status: .draft,
            createdAt: createdAt,
            updatedAt: now(),
            documentDate: input.classificationResult?.documentDate ?? input.capturedAt,
            localPDFPath: pdfPath,
            thumbnailPath: thumbnailPath
        )

        document.pages = pages.map { page in
            ScanPage(
                id: page.id,
                document: document,
                pageIndex: page.pageIndex,
                imageURL: page.imageURL,
                processedImageURL: page.processedImageURL,
                metadata: page.metadata,
                createdAt: createdAt
            )
        }
        if let classificationResult = input.classificationResult {
            applyClassification(classificationResult, to: document)
        }
        return document
    }

    /// 将确认后的分类结果写入文档元数据。
    ///
    /// 标签会通过仓储查找或创建，避免每次保存都生成重复标签；保存文档失败仍会由外层事务回滚文件目录。
    private func applyClassification(_ result: DocumentClassificationResult, to document: ScanDocument) {
        document.title = normalizedTitle(result.title, classificationResult: result, source: document.source, capturedAt: document.createdAt)
        document.categoryId = result.categoryID
        document.documentDate = result.documentDate ?? document.documentDate
        document.summary = classificationSummary(for: result)

        do {
            let tags = try repository.findOrCreateTags(named: result.tags)
            document.tags = tags
            for tag in tags {
                tag.usageCount += 1
            }
        } catch {
            // 标签推荐是增强能力，失败不应阻断文档保存；分类和标题仍会正常写入。
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            AppLogger.classification.error(
                "自动分类标签写入失败，documentID: \(document.id.uuidString, privacy: .public), error: \(safeDetail, privacy: .public)"
            )
        }
    }

    /// 生成不包含 OCR 原文的分类摘要，供详情页后续展示调试信息。
    private func classificationSummary(for result: DocumentClassificationResult) -> String {
        var parts = [
            "自动分类：\(DocumentCategoryCatalog.name(for: result.categoryID))",
            String(format: "置信度 %.0f%%", result.confidence * 100)
        ]
        if let amount = result.amount, !amount.isEmpty {
            parts.append("金额 \(amount)")
        }
        if !result.reason.isEmpty {
            parts.append(result.reason)
        }
        return parts.joined(separator: " · ")
    }

    /// 生成可读标题，避免空字符串进入文档库列表。
    private func normalizedTitle(
        _ title: String?,
        classificationResult: DocumentClassificationResult?,
        source: DocumentSource,
        capturedAt: Date
    ) -> String {
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard trimmedTitle.isEmpty else { return trimmedTitle }

        let classifiedTitle = classificationResult?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard classifiedTitle.isEmpty else { return classifiedTitle }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "\(source.title) \(formatter.string(from: capturedAt))"
    }

    /// 生成固定页文件名，便于排查和未来批量导出。
    private func permanentPageFileName(pageIndex: Int, sourceURL: URL, suffix: String? = nil) -> String {
        let sourceExtension = sourceURL.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileExtension = sourceExtension.isEmpty ? "jpg" : sourceExtension.lowercased()
        let suffixPart = suffix.map { "-\($0)" } ?? ""
        return String(format: "page-%03d%@.%@", pageIndex + 1, suffixPart, fileExtension)
    }
}

/// 文档保存用例错误。
enum SaveDocumentError: LocalizedError, Equatable {
    case emptyPages

    var errorDescription: String? {
        switch self {
        case .emptyPages:
            return "没有可保存的扫描页面。"
        }
    }
}