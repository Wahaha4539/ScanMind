import Foundation
import SwiftData

/// ScanMind 的 SwiftData Schema 定义。
///
/// 把 Schema 集中在一个入口，后续增加迁移计划或测试内存库时可以复用。
enum ScanMindSchema {
    static let schema = Schema(ScanMindVersionedSchemaV1.models)
}

/// SwiftData V1 Schema 预留。
///
/// 当前暂不执行跨版本迁移，但先集中声明版本号和模型清单，后续字段变更时可在此基础上增加 V2 Schema
/// 与迁移阶段，避免模型散落后难以维护迁移路径。
enum ScanMindVersionedSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
        ScanDocument.self,
        ScanPage.self,
        DocumentCategory.self,
        DocumentTag.self,
        OCRTextBlock.self,
        OCRLine.self
        ]
    }
}

/// 文档分类模型。
///
/// 系统分类使用稳定字符串 ID，便于规则分类、搜索筛选和后续 iCloud 同步保持一致。
@Model
final class DocumentCategory {
    @Attribute(.unique) var id: String
    var name: String
    var iconName: String
    var isSystem: Bool
    var sortOrder: Int

    init(
        id: String,
        name: String,
        iconName: String,
        isSystem: Bool = true,
        sortOrder: Int
    ) {
        self.id = id
        self.name = name
        self.iconName = iconName
        self.isSystem = isSystem
        self.sortOrder = sortOrder
    }
}

extension DocumentCategory {
    /// MVP 预置的 12 个系统分类。
    ///
    /// 副作用：无。调用方可在应用首次启动或迁移流程中按需写入 SwiftData。
    static var systemCategories: [DocumentCategory] {
        DocumentCategoryCatalog.systemCategories.map { category in
            DocumentCategory(
                id: category.id,
                name: category.name,
                iconName: category.iconName,
                sortOrder: category.sortOrder
            )
        }
    }
}

/// 系统分类种子写入器。
///
/// 启动时幂等写入 12 个系统分类，并同步更新名称、图标和排序，确保规则分类与 UI 筛选目录保持一致。
@MainActor
enum SystemCategorySeeder {
    /// 写入或更新系统分类。
    ///
    /// - Parameter modelContext: 应用 SwiftData 主上下文。
    /// - Throws: 查询或保存 SwiftData 失败时抛出底层错误。
    static func seed(in modelContext: ModelContext) throws {
        let descriptor = FetchDescriptor<DocumentCategory>(sortBy: [SortDescriptor(\.sortOrder, order: .forward)])
        let existingCategories = try modelContext.fetch(descriptor)
        var hasChanges = false

        for seedCategory in DocumentCategoryCatalog.systemCategories {
            if let existingCategory = existingCategories.first(where: { $0.id == seedCategory.id }) {
                hasChanges = update(existingCategory, from: seedCategory) || hasChanges
            } else {
                modelContext.insert(
                    DocumentCategory(
                        id: seedCategory.id,
                        name: seedCategory.name,
                        iconName: seedCategory.iconName,
                        sortOrder: seedCategory.sortOrder
                    )
                )
                hasChanges = true
            }
        }

        if hasChanges {
            try modelContext.save()
        }
    }

    /// 将已有分类更新到最新系统定义。
    private static func update(_ category: DocumentCategory, from seedCategory: SystemDocumentCategory) -> Bool {
        var hasChanges = false

        if category.name != seedCategory.name {
            category.name = seedCategory.name
            hasChanges = true
        }
        if category.iconName != seedCategory.iconName {
            category.iconName = seedCategory.iconName
            hasChanges = true
        }
        if category.sortOrder != seedCategory.sortOrder {
            category.sortOrder = seedCategory.sortOrder
            hasChanges = true
        }
        if !category.isSystem {
            category.isSystem = true
            hasChanges = true
        }

        return hasChanges
    }
}

/// 独立标签模型。
///
/// 替代早期逗号分隔标签方案，后续可继续扩展颜色、排序和文档多对多关系。
@Model
final class DocumentTag {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var usageCount: Int

    init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(),
        usageCount: Int = 0
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.createdAt = createdAt
        self.usageCount = usageCount
    }
}

/// SwiftData 容器工厂。
enum SwiftDataStoreFactory {
    /// 创建应用使用的 `ModelContainer`。
    ///
    /// - Parameter inMemory: 是否使用内存存储，通常只在预览或测试中开启。
    /// - Returns: 已按 ScanMind Schema 配置的 SwiftData 容器。
    /// - Throws: SwiftData 初始化失败时抛出底层错误。
    static func makeModelContainer(inMemory: Bool = false) throws -> ModelContainer {
        let configuration = ModelConfiguration(
            schema: ScanMindSchema.schema,
            isStoredInMemoryOnly: inMemory
        )

        return try ModelContainer(
            for: ScanMindSchema.schema,
            configurations: [configuration]
        )
    }
}

/// 用户扫描或导入的一份文档。
@Model
final class ScanDocument {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var categoryId: String
    var documentDate: Date?
    var statusRaw: String
    var sourceRaw: String
    var ocrText: String
    var notes: String?
    var summary: String?
    var isStarred: Bool
    var isDeleted: Bool
    var deletedAt: Date?
    var localPDFPath: String?
    var thumbnailPath: String?
    var syncStatusRaw: String

    @Relationship(deleteRule: .nullify)
    var tags: [DocumentTag] = []

    @Relationship(deleteRule: .cascade, inverse: \ScanPage.document)
    var pages: [ScanPage] = []

    init(
        id: UUID = UUID(),
        title: String,
        source: DocumentSource,
        categoryId: String = "other",
        status: DocumentStatus = .draft,
        syncStatus: DocumentSyncStatus = .localOnly,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        documentDate: Date? = nil,
        ocrText: String = "",
        notes: String? = nil,
        summary: String? = nil,
        isStarred: Bool = false,
        isDeleted: Bool = false,
        deletedAt: Date? = nil,
        localPDFPath: String? = nil,
        thumbnailPath: String? = nil,
        tags: [DocumentTag] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.categoryId = categoryId
        self.documentDate = documentDate
        self.statusRaw = status.rawValue
        self.sourceRaw = source.rawValue
        self.ocrText = ocrText
        self.notes = notes
        self.summary = summary
        self.isStarred = isStarred
        self.isDeleted = isDeleted
        self.deletedAt = deletedAt
        self.localPDFPath = localPDFPath
        self.thumbnailPath = thumbnailPath
        self.syncStatusRaw = syncStatus.rawValue
        self.tags = tags
    }

    /// 文档处理状态的类型安全访问器。
    var status: DocumentStatus {
        get { DocumentStatus(rawValue: statusRaw) ?? .draft }
        set { statusRaw = newValue.rawValue }
    }

    /// 文档来源的类型安全访问器。
    var source: DocumentSource {
        get { DocumentSource(rawValue: sourceRaw) ?? .camera }
        set { sourceRaw = newValue.rawValue }
    }

    /// 云同步状态的类型安全访问器。
    var syncStatus: DocumentSyncStatus {
        get { DocumentSyncStatus(rawValue: syncStatusRaw) ?? .localOnly }
        set { syncStatusRaw = newValue.rawValue }
    }

    /// 标签名称快照，用于列表、搜索和调试输出。
    var tagNames: [String] {
        tags.map(\.name).filter { !$0.isEmpty }
    }

    /// 文档页数。
    var pageCount: Int {
        pages.count
    }

    /// 合并后的 OCR 文本预览。
    var fullTextPreview: String {
        if !ocrText.isEmpty {
            return ocrText
        }

        pages
            .sorted { $0.pageIndex < $1.pageIndex }
            .compactMap(\.recognizedText)
            .joined(separator: "\n")
    }

    /// 刷新更新时间。
    func touch() {
        updatedAt = Date()
    }

    /// 标记文档需要重新上传到云端。
    ///
    /// `localOnly` 表示用户尚未开启或执行过同步，保留该状态能避免本地文档误显示为待上传。
    func markNeedsCloudSync() {
        guard syncStatus != .localOnly else { return }
        syncStatus = .pendingUpload
    }
}

/// 扫描文档中的单页图像。
@Model
final class ScanPage {
    @Attribute(.unique) var id: UUID
    var document: ScanDocument?
    var pageIndex: Int
    var imageURLString: String
    var processedImageURLString: String?
    var imageWidth: Double
    var imageHeight: Double
    var createdAt: Date
    var recognizedText: String?
    var ocrStatusRaw: String
    var confidence: Double

    @Relationship(deleteRule: .cascade, inverse: \OCRTextBlock.page)
    var textBlocks: [OCRTextBlock] = []

    init(
        id: UUID = UUID(),
        document: ScanDocument? = nil,
        pageIndex: Int,
        imageURL: URL,
        processedImageURL: URL? = nil,
        metadata: PageImageMetadata,
        createdAt: Date = Date(),
        recognizedText: String? = nil,
        ocrStatus: OCRStatus = .pending,
        confidence: Double = 0
    ) {
        self.id = id
        self.document = document
        self.pageIndex = pageIndex
        self.imageURLString = imageURL.absoluteString
        self.processedImageURLString = processedImageURL?.absoluteString
        self.imageWidth = metadata.width
        self.imageHeight = metadata.height
        self.createdAt = createdAt
        self.recognizedText = recognizedText
        self.ocrStatusRaw = ocrStatus.rawValue
        self.confidence = confidence
    }

    /// 原始图像地址。
    var imageURL: URL? {
        get { URL(string: imageURLString) }
        set { imageURLString = newValue?.absoluteString ?? "" }
    }

    /// 预处理后图像地址，例如裁边、增强对比度后的版本。
    var processedImageURL: URL? {
        get {
            guard let processedImageURLString else { return nil }
            return URL(string: processedImageURLString)
        }
        set { processedImageURLString = newValue?.absoluteString }
    }

    /// OCR 状态的类型安全访问器。
    var ocrStatus: OCRStatus {
        get { OCRStatus(rawValue: ocrStatusRaw) ?? .pending }
        set { ocrStatusRaw = newValue.rawValue }
    }

    /// 页面图像尺寸访问器。
    var metadata: PageImageMetadata {
        get { PageImageMetadata(width: imageWidth, height: imageHeight) }
        set {
            imageWidth = newValue.width
            imageHeight = newValue.height
        }
    }

    /// 使用 OCR 结果回填页面与文本块。
    ///
    /// 副作用：替换当前页面已关联的文本块，并更新整页文本和置信度。
    func applyOCRResult(_ result: OCRResult) {
        recognizedText = result.fullText
        ocrStatus = .done
        confidence = result.averageConfidence

        // 骨架阶段直接替换内存关系；如果页面已持久化且需要删除旧对象，调用方应配合 ModelContext 删除孤儿对象。
        textBlocks = result.blocks.map { blockResult in
            let block = OCRTextBlock(
                page: self,
                text: blockResult.text,
                confidence: blockResult.confidence,
                boundingBox: blockResult.boundingBox,
                position: blockResult.position
            )

            block.lines = blockResult.lines.map { lineResult in
                OCRLine(
                    block: block,
                    text: lineResult.text,
                    confidence: lineResult.confidence,
                    boundingBox: lineResult.boundingBox,
                    position: lineResult.position
                )
            }

            return block
        }

        if let document {
            // 页面 OCR 完成后同步刷新文档聚合文本，避免列表、搜索和详情读取到旧内容。
            let orderedPages = document.pages
                .sorted { $0.pageIndex < $1.pageIndex }
            document.ocrText = orderedPages
                .compactMap(\.recognizedText)
                .joined(separator: "\n")
            document.status = documentStatus(afterUpdating: orderedPages)
            document.touch()
        }
    }

    /// 根据所有页面的 OCR 状态推导文档状态。
    ///
    /// 单页重试或并发识别时可能只完成部分页面，因此不能在任意一页完成后直接把整份文档标记为完成。
    private func documentStatus(afterUpdating pages: [ScanPage]) -> DocumentStatus {
        if pages.allSatisfy({ $0.ocrStatus == .done }) {
            return .completed
        }

        if pages.contains(where: { $0.ocrStatus == .failed }) {
            return .failed
        }

        if pages.contains(where: { $0.ocrStatus == .processing }) {
            return .recognizing
        }

        return .draft
    }
}

/// OCR 识别出的文本块。
@Model
final class OCRTextBlock {
    @Attribute(.unique) var id: UUID
    var page: ScanPage?
    var text: String
    var confidence: Double
    var boundingBoxX: Double
    var boundingBoxY: Double
    var boundingBoxWidth: Double
    var boundingBoxHeight: Double
    var position: Int

    @Relationship(deleteRule: .cascade, inverse: \OCRLine.block)
    var lines: [OCRLine] = []

    init(
        id: UUID = UUID(),
        page: ScanPage? = nil,
        text: String,
        confidence: Double,
        boundingBox: NormalizedRect,
        position: Int
    ) {
        self.id = id
        self.page = page
        self.text = text
        self.confidence = confidence
        self.boundingBoxX = boundingBox.x
        self.boundingBoxY = boundingBox.y
        self.boundingBoxWidth = boundingBox.width
        self.boundingBoxHeight = boundingBox.height
        self.position = position
    }

    /// 文本块在页面中的归一化坐标。
    var boundingBox: NormalizedRect {
        get {
            NormalizedRect(
                x: boundingBoxX,
                y: boundingBoxY,
                width: boundingBoxWidth,
                height: boundingBoxHeight
            )
        }
        set {
            boundingBoxX = newValue.x
            boundingBoxY = newValue.y
            boundingBoxWidth = newValue.width
            boundingBoxHeight = newValue.height
        }
    }
}

/// OCR 文本块中的单行文本。
@Model
final class OCRLine {
    @Attribute(.unique) var id: UUID
    var block: OCRTextBlock?
    var text: String
    var confidence: Double
    var boundingBoxX: Double
    var boundingBoxY: Double
    var boundingBoxWidth: Double
    var boundingBoxHeight: Double
    var position: Int

    init(
        id: UUID = UUID(),
        block: OCRTextBlock? = nil,
        text: String,
        confidence: Double,
        boundingBox: NormalizedRect,
        position: Int
    ) {
        self.id = id
        self.block = block
        self.text = text
        self.confidence = confidence
        self.boundingBoxX = boundingBox.x
        self.boundingBoxY = boundingBox.y
        self.boundingBoxWidth = boundingBox.width
        self.boundingBoxHeight = boundingBox.height
        self.position = position
    }

    /// 文本行在页面中的归一化坐标。
    var boundingBox: NormalizedRect {
        get {
            NormalizedRect(
                x: boundingBoxX,
                y: boundingBoxY,
                width: boundingBoxWidth,
                height: boundingBoxHeight
            )
        }
        set {
            boundingBoxX = newValue.x
            boundingBoxY = newValue.y
            boundingBoxWidth = newValue.width
            boundingBoxHeight = newValue.height
        }
    }
}