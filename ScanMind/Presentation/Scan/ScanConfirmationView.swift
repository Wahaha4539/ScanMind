import SwiftUI
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#endif

/// 扫描结果确认页。
///
/// 负责把 `ScanCaptureService` 返回的所有页面按页码展示成缩略图网格，供用户在进入保存流程前快速核对。
/// 当前确认页支持预览、删除和拖拽重排；生成 PDF 与保存文档会在后续 D 系列任务中接入。
struct ScanConfirmationView: View {
    @Environment(\.appDependencies) private var dependencies

    let scanResult: ScanCaptureResult
    let onSave: (ScanCaptureResult, [ScannedPage], DocumentClassificationResult?) -> Void

    @State private var pages: [ScannedPage]
    @State private var draggingPageID: UUID?
    @State private var classificationDraft: DocumentClassificationDraft?
    @State private var isPreparingClassification = false
    @State private var hasPreparedClassification = false
    @State private var classificationErrorMessage: String?

    private let columns = [
        GridItem(.flexible(), spacing: DesignTokens.Spacing.medium),
        GridItem(.flexible(), spacing: DesignTokens.Spacing.medium)
    ]

    init(
        scanResult: ScanCaptureResult,
        onSave: @escaping (ScanCaptureResult, [ScannedPage], DocumentClassificationResult?) -> Void = { _, _, _ in }
    ) {
        self.scanResult = scanResult
        self.onSave = onSave

        // 确认页以扫描顺序作为初始页面顺序；删除后会重新编号，避免后续保存出现页码空洞。
        _pages = State(initialValue: scanResult.pages.sorted { $0.pageIndex < $1.pageIndex })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.large) {
                ScanConfirmationSummary(pageCount: pages.count, capturedAt: scanResult.capturedAt)

                if pages.isEmpty {
                    ContentUnavailableView(
                        "暂无页面",
                        systemImage: "doc.text.viewfinder",
                        description: Text("没有可确认的扫描页面，请返回重新扫描。")
                    )
                    .frame(maxWidth: .infinity)
                } else {
                    LazyVGrid(columns: columns, spacing: DesignTokens.Spacing.medium) {
                        ForEach(pages) { page in
                            ScanPageThumbnailCard(page: page) {
                                deletePage(page)
                            }
                            .opacity(draggingPageID == page.id ? 0.55 : 1)
                            .onDrag {
                                draggingPageID = page.id
                                return NSItemProvider(object: page.id.uuidString as NSString)
                            }
                            .onDrop(
                                of: [UTType.text],
                                delegate: ScanPageDropDelegate(
                                    targetPage: page,
                                    pages: $pages,
                                    draggingPageID: $draggingPageID
                                )
                            )
                        }
                    }
                }

                ScanClassificationConfirmationCard(
                    draft: classificationDraft,
                    isPreparing: isPreparingClassification,
                    errorMessage: classificationErrorMessage,
                    onTitleChange: updateClassificationTitle,
                    onCategoryChange: updateClassificationCategory,
                    onTagTextChange: updateClassificationTagText
                )

                ScanConfirmationNextStepCard(
                    canSave: !pages.isEmpty,
                    onSave: saveWithClassificationFeedback
                )
            }
            .padding(DesignTokens.Spacing.medium)
        }
        .background(DesignTokens.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle("确认扫描结果")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await prepareClassificationDraftIfNeeded()
        }
    }

    /// 从确认列表中删除页面并重建连续页码。
    ///
    /// 这里只更新确认页本地状态，不删除临时扫描文件；后续保存/回滚流程接入后再统一管理文件生命周期。
    private func deletePage(_ page: ScannedPage) {
        pages.removeAll { $0.id == page.id }
        renumberPages()
        resetClassificationDraft()
    }

    /// 将当前页面顺序重新编号为从 0 开始的连续页码。
    private func renumberPages() {
        pages = pages.enumerated().map { index, page in
            var updatedPage = page
            updatedPage.pageIndex = index
            return updatedPage
        }
    }

    /// 预先执行 OCR 和分类，为保存前确认页生成推荐标题、分类和标签。
    ///
    /// 副作用：读取临时图片、调用本地/可选远程分类服务，并更新确认页草稿状态；分类服务失败时会本地兜底。
    @MainActor
    private func prepareClassificationDraftIfNeeded() async {
        guard !hasPreparedClassification, !pages.isEmpty else { return }

        hasPreparedClassification = true
        isPreparingClassification = true
        classificationErrorMessage = nil
        defer { isPreparingClassification = false }

        let inputPages = makeOCRInputPages()
        let ocrText = await preRecognizeText(from: inputPages)
        guard !ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            classificationDraft = nil
            return
        }
        let input = DocumentClassificationInput(
            title: "",
            ocrText: ocrText,
            createdAt: scanResult.capturedAt,
            source: scanResult.source
        )

        do {
            let result = try await dependencies.makeClassificationService().classify(input)
            classificationDraft = DocumentClassificationDraft(suggestedResult: result)
        } catch {
            // 分类服务本身失败时仍提供本地规则兜底，确保用户始终可以进入保存流程。
            let result = KeywordRuleClassifier().classify(input)
            classificationDraft = DocumentClassificationDraft(suggestedResult: result)
            classificationErrorMessage = "自动分类服务暂不可用，已使用本地规则兜底。"
        }
    }

    /// 在确认页提前识别临时图片文字，供规则分类使用。
    @MainActor
    private func preRecognizeText(from inputPages: [OCRInputPage]) async -> String {
        do {
            let queueManager = OCRQueueManager(service: dependencies.makeOCRService())
            let results = try await queueManager.recognizeText(in: inputPages, configuration: OCRConfiguration())
            let textByPageID = Dictionary(uniqueKeysWithValues: results.map { ($0.pageID, $0.fullText) })
            return inputPages
                .compactMap { textByPageID[$0.id] }
                .joined(separator: "\n")
        } catch {
            classificationErrorMessage = "暂未能提前识别文字，可先保存后由后台 OCR 继续自动分类。"
            return ""
        }
    }

    /// 将当前确认页页面转换为 OCR 输入，并保持用户调整后的顺序。
    private func makeOCRInputPages() -> [OCRInputPage] {
        pages.sorted { $0.pageIndex < $1.pageIndex }
            .map { page in
                OCRInputPage(id: page.id, imageURL: page.processedImageURL ?? page.imageURL, pageIndex: page.pageIndex)
            }
    }

    /// 更新分类草稿标题。
    private func updateClassificationTitle(_ title: String) {
        guard var draft = classificationDraft else { return }
        draft.updateTitle(title)
        classificationDraft = draft
    }

    /// 更新分类草稿分类。
    private func updateClassificationCategory(_ categoryID: String) {
        guard var draft = classificationDraft else { return }
        draft.updateCategoryID(categoryID)
        classificationDraft = draft
    }

    /// 更新分类草稿标签。
    private func updateClassificationTagText(_ tagText: String) {
        guard var draft = classificationDraft else { return }
        draft.updateTagText(tagText)
        classificationDraft = draft
    }

    /// 页面集合变化后重置分类草稿，避免删除页面后仍使用旧 OCR 文本生成的建议。
    private func resetClassificationDraft() {
        classificationDraft = nil
        classificationErrorMessage = nil
        hasPreparedClassification = false
        Task { await prepareClassificationDraftIfNeeded() }
    }

    /// 保存前记录用户对推荐分类的纠正，再把最终确认结果交给保存用例。
    private func saveWithClassificationFeedback() {
        if let classificationDraft, classificationDraft.isUserModified {
            let confirmedResult = classificationDraft.confirmedResult
            ClassificationFeedbackAnalytics.recordCorrection(
                documentID: scanResult.id,
                suggestedResult: classificationDraft.suggestedResult,
                correctedCategoryID: confirmedResult.categoryID,
                correctedTitle: confirmedResult.title,
                source: "scan_confirmation"
            )
        }

        onSave(scanResult, pages, classificationDraft?.confirmedResult)
    }
}

/// 扫描确认页顶部摘要。
private struct ScanConfirmationSummary: View {
    let pageCount: Int
    let capturedAt: Date

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.small) {
            Text("请检查页面")
                .font(DesignTokens.FontToken.title)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)

            Text("已保留 \(pageCount) 页。确认每页内容清晰后，后续任务会在这里继续保存为 PDF。")
                .font(DesignTokens.FontToken.body)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)

            LabeledContent("扫描时间", value: capturedAt.formatted(date: .abbreviated, time: .shortened))
                .font(DesignTokens.FontToken.caption)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
        }
        .padding(DesignTokens.Spacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            DesignTokens.ColorToken.cardBackground,
            in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large)
        )
    }
}

/// 单页缩略图卡片。
private struct ScanPageThumbnailCard: View {
    let page: ScannedPage
    let onDelete: () -> Void

    private var previewURL: URL {
        page.processedImageURL ?? page.imageURL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xSmall) {
            ScanPageThumbnailImage(imageURL: previewURL)
                .frame(maxWidth: .infinity)
                .aspectRatio(0.72, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium)
                        .stroke(Color.black.opacity(0.06), lineWidth: 1)
                )
                .overlay(alignment: .topTrailing) {
                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "trash.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                            .padding(DesignTokens.Spacing.xSmall)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .padding(DesignTokens.Spacing.xSmall)
                    .accessibilityLabel("删除第 \(page.pageIndex + 1) 页")
                }
                .shadow(color: Color.black.opacity(0.08), radius: 8, x: 0, y: 4)

            Text("第 \(page.pageIndex + 1) 页")
                .font(DesignTokens.FontToken.caption.bold())
                .foregroundStyle(DesignTokens.ColorToken.primaryText)
                .frame(maxWidth: .infinity, alignment: .center)

            Text("长按拖动可调整顺序")
                .font(DesignTokens.FontToken.caption)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("第 \(page.pageIndex + 1) 页缩略图")
        .accessibilityHint("可点击右上角按钮删除该页")
    }
}

/// 本地扫描图片缩略图。
///
/// C-11 生成固定缩略图前，确认页直接读取扫描临时图片做预览；读取失败时显示明确占位，便于排查文件路径问题。
private struct ScanPageThumbnailImage: View {
    let imageURL: URL

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color(.secondarySystemGroupedBackground))

#if canImport(UIKit)
            if let image = UIImage(contentsOfFile: imageURL.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                missingImagePlaceholder
            }
#else
            missingImagePlaceholder
#endif
        }
        .clipped()
    }

    private var missingImagePlaceholder: some View {
        VStack(spacing: DesignTokens.Spacing.xSmall) {
            Image(systemName: "photo")
                .font(.title2)
            Text("无法加载")
                .font(DesignTokens.FontToken.caption)
        }
        .foregroundStyle(DesignTokens.ColorToken.secondaryText)
    }
}

/// 自动分类确认卡片。
///
/// 展示推荐分类、置信度、标题和标签；用户可在保存前修改，修改会作为纠正记录写入本地反馈。
private struct ScanClassificationConfirmationCard: View {
    let draft: DocumentClassificationDraft?
    let isPreparing: Bool
    let errorMessage: String?
    let onTitleChange: (String) -> Void
    let onCategoryChange: (String) -> Void
    let onTagTextChange: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.medium) {
            header

            if isPreparing {
                ProgressView("正在识别文字并推荐分类…")
                    .font(DesignTokens.FontToken.caption)
            } else if let draft {
                classificationForm(for: draft)
            } else {
                Text("保存时会先归入“其他”，后台 OCR 完成后会继续尝试自动分类。")
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(DesignTokens.ColorToken.secondaryText)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(DesignTokens.Spacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            DesignTokens.ColorToken.cardBackground,
            in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large)
        )
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xSmall) {
            Label("自动分类确认", systemImage: "sparkles")
                .font(DesignTokens.FontToken.headline)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)

            Text("推荐结果可修改；低置信度会默认归入“其他”或标记“待确认”。")
                .font(DesignTokens.FontToken.caption)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
        }
    }

    private func classificationForm(for draft: DocumentClassificationDraft) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.small) {
            TextField(
                "文档标题",
                text: Binding(get: { draft.title }, set: onTitleChange)
            )
            .textFieldStyle(.roundedBorder)

            Picker(
                "分类",
                selection: Binding(get: { draft.categoryID }, set: onCategoryChange)
            ) {
                ForEach(DocumentCategoryCatalog.systemCategories) { category in
                    Label(category.name, systemImage: category.iconName)
                        .tag(category.id)
                }
            }
            .pickerStyle(.menu)

            TextField(
                "推荐标签，用逗号分隔",
                text: Binding(get: { draft.tagText }, set: onTagTextChange)
            )
            .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
                Text("置信度：\(confidenceText(for: draft.suggestedResult.confidence))")
                if !draft.suggestedResult.reason.isEmpty {
                    Text(draft.suggestedResult.reason)
                }
                if let amount = draft.suggestedResult.amount, !amount.isEmpty {
                    Text("金额：\(amount)")
                }
            }
            .font(DesignTokens.FontToken.caption)
            .foregroundStyle(DesignTokens.ColorToken.secondaryText)
        }
    }

    private func confidenceText(for confidence: Double) -> String {
        let percent = Int((confidence * 100).rounded())
        switch confidence {
        case 0.85...:
            return "\(percent)% · 已自动分类"
        case 0.60..<0.85:
            return "\(percent)% · 建议确认"
        default:
            return "\(percent)% · 已归入其他"
        }
    }
}

/// 后续操作提示卡片。
private struct ScanConfirmationNextStepCard: View {
    let canSave: Bool
    let onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.small) {
            Label {
                Text("拖动缩略图可调整页面顺序；确认无误后会生成 PDF、封面并保存到文档库。")
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(DesignTokens.ColorToken.secondaryText)
            } icon: {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(DesignTokens.ColorToken.accent)
            }

            Button(action: onSave) {
                Label("保存到文档库", systemImage: "tray.and.arrow.down.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canSave)
        }
        .padding(DesignTokens.Spacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            DesignTokens.ColorToken.accent.opacity(0.10),
            in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium)
        )
    }
}

/// 缩略图拖拽排序处理器。
///
/// DropDelegate 只维护确认页内存状态；每次移动后重建页码，确保后续保存流程能拿到连续顺序。
private struct ScanPageDropDelegate: DropDelegate {
    let targetPage: ScannedPage
    @Binding var pages: [ScannedPage]
    @Binding var draggingPageID: UUID?

    func dropEntered(info: DropInfo) {
        guard
            let draggingPageID,
            draggingPageID != targetPage.id,
            let fromIndex = pages.firstIndex(where: { $0.id == draggingPageID }),
            let toIndex = pages.firstIndex(where: { $0.id == targetPage.id })
        else { return }

        withAnimation(.snappy) {
            let movedPage = pages.remove(at: fromIndex)
            pages.insert(movedPage, at: toIndex)
            renumberPages()
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingPageID = nil
        renumberPages()
        return true
    }

    /// 将拖拽后的页面顺序同步回 `pageIndex`。
    private func renumberPages() {
        for index in pages.indices {
            pages[index].pageIndex = index
        }
    }
}

#Preview {
    NavigationStack {
        ScanConfirmationView(scanResult: ScanCaptureResult(pages: []))
    }
}