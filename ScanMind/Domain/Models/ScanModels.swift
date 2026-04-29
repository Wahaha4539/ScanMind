import Foundation

/// 扫描文档的来源。
enum DocumentSource: String, Codable, CaseIterable, Sendable {
    case camera
    case photoLibrary
    case fileImport

    /// 面向界面显示的中文标题。
    var title: String {
        switch self {
        case .camera:
            return "相机扫描"
        case .photoLibrary:
            return "相册导入"
        case .fileImport:
            return "文件导入"
        }
    }
}

/// 扫描文档在本地处理流程中的状态。
enum DocumentStatus: String, Codable, CaseIterable, Sendable {
    case draft
    case recognizing
    case completed
    case failed

    /// 面向界面显示的中文标题。
    var title: String {
        switch self {
        case .draft:
            return "待处理"
        case .recognizing:
            return "识别中"
        case .completed:
            return "已完成"
        case .failed:
            return "处理失败"
        }
    }
}

/// 文档与云端同步之间的状态。
enum DocumentSyncStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case localOnly
    case pendingUpload
    case syncing
    case synced
    case failed

    /// 面向界面显示的中文标题。
    var title: String {
        switch self {
        case .localOnly:
            return "仅本地"
        case .pendingUpload:
            return "等待同步"
        case .syncing:
            return "同步中"
        case .synced:
            return "已同步"
        case .failed:
            return "同步失败"
        }
    }

    /// 面向界面展示的 SF Symbols 图标名。
    var systemImage: String {
        switch self {
        case .localOnly:
            return "externaldrive"
        case .pendingUpload:
            return "clock.arrow.circlepath"
        case .syncing:
            return "arrow.triangle.2.circlepath.icloud"
        case .synced:
            return "checkmark.icloud"
        case .failed:
            return "exclamationmark.icloud"
        }
    }
}

/// 单页 OCR 识别状态。
enum OCRStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case processing
    case done
    case failed

    /// 面向界面显示的中文标题。
    var title: String {
        switch self {
        case .pending:
            return "待识别"
        case .processing:
            return "识别中"
        case .done:
            return "已识别"
        case .failed:
            return "识别失败"
        }
    }
}

/// 页面图像的像素级元数据。
///
/// 使用自定义结构而不是 `CGSize`，是为了让领域模型保持 `Codable` 和 `Sendable`。
struct PageImageMetadata: Codable, Equatable, Sendable {
    var width: Double
    var height: Double

    init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// 归一化坐标系下的矩形区域。
///
/// `x/y/width/height` 约定为 0...1，便于跨不同图像尺寸保存 OCR 坐标。
struct NormalizedRect: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// 扫描服务输出的单页结果。
struct ScannedPage: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var imageURL: URL
    var processedImageURL: URL?
    var metadata: PageImageMetadata
    var pageIndex: Int

    init(
        id: UUID = UUID(),
        imageURL: URL,
        processedImageURL: URL? = nil,
        metadata: PageImageMetadata,
        pageIndex: Int
    ) {
        self.id = id
        self.imageURL = imageURL
        self.processedImageURL = processedImageURL
        self.metadata = metadata
        self.pageIndex = pageIndex
    }
}

/// 扫描行为配置。
struct ScanCaptureConfiguration: Codable, Equatable, Sendable {
    var jpegCompressionQuality: Double
    var shouldDetectEdges: Bool

    init(jpegCompressionQuality: Double = 0.9, shouldDetectEdges: Bool = true) {
        self.jpegCompressionQuality = jpegCompressionQuality
        self.shouldDetectEdges = shouldDetectEdges
    }
}

/// 扫描服务完成后返回的结构化结果。
struct ScanCaptureResult: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var pages: [ScannedPage]
    var source: DocumentSource
    var capturedAt: Date

    init(
        id: UUID = UUID(),
        pages: [ScannedPage],
        source: DocumentSource = .camera,
        capturedAt: Date = Date()
    ) {
        self.id = id
        self.pages = pages
        self.source = source
        self.capturedAt = capturedAt
    }
}

/// 扫描服务可能抛出的错误。
enum ScanCaptureError: LocalizedError, Equatable {
    case platformUnavailable
    case presenterUnavailable
    case cancelled
    case imageEncodingFailed(pageIndex: Int)

    var errorDescription: String? {
        switch self {
        case .platformUnavailable:
            return "当前平台不支持文档扫描。"
        case .presenterUnavailable:
            return "无法展示系统扫描界面。"
        case .cancelled:
            return "用户取消了扫描。"
        case let .imageEncodingFailed(pageIndex):
            return "第 \(pageIndex + 1) 页图片编码失败。"
        }
    }
}

/// OCR 服务的输入页面。
struct OCRInputPage: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var imageURL: URL
    var pageIndex: Int

    init(id: UUID = UUID(), imageURL: URL, pageIndex: Int) {
        self.id = id
        self.imageURL = imageURL
        self.pageIndex = pageIndex
    }
}

/// OCR 识别质量选项。
enum OCRRecognitionQuality: String, Codable, CaseIterable, Sendable {
    case fast
    case accurate
}

/// OCR 识别配置。
struct OCRConfiguration: Codable, Equatable, Sendable {
    var recognitionLanguages: [String]
    var quality: OCRRecognitionQuality
    var usesLanguageCorrection: Bool
    var minimumTextHeight: Double

    init(
        recognitionLanguages: [String] = ["zh-Hans", "en-US"],
        quality: OCRRecognitionQuality = .accurate,
        usesLanguageCorrection: Bool = true,
        minimumTextHeight: Double = 0
    ) {
        self.recognitionLanguages = recognitionLanguages
        self.quality = quality
        self.usesLanguageCorrection = usesLanguageCorrection
        self.minimumTextHeight = minimumTextHeight
    }
}

/// OCR 服务返回的单页识别结果。
struct OCRResult: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var pageID: UUID
    var fullText: String
    var blocks: [OCRTextBlockResult]
    var averageConfidence: Double
    var recognizedLanguages: [String]

    init(
        id: UUID = UUID(),
        pageID: UUID,
        fullText: String,
        blocks: [OCRTextBlockResult],
        averageConfidence: Double,
        recognizedLanguages: [String] = []
    ) {
        self.id = id
        self.pageID = pageID
        self.fullText = fullText
        self.blocks = blocks
        self.averageConfidence = averageConfidence
        self.recognizedLanguages = recognizedLanguages
    }
}

/// OCR 识别出的文本块。
struct OCRTextBlockResult: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var text: String
    var confidence: Double
    var boundingBox: NormalizedRect
    var position: Int
    var lines: [OCRTextLineResult]

    init(
        id: UUID = UUID(),
        text: String,
        confidence: Double,
        boundingBox: NormalizedRect,
        position: Int,
        lines: [OCRTextLineResult] = []
    ) {
        self.id = id
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox
        self.position = position
        self.lines = lines
    }
}

/// OCR 文本块中的单行文本。
struct OCRTextLineResult: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var text: String
    var confidence: Double
    var boundingBox: NormalizedRect
    var position: Int

    init(
        id: UUID = UUID(),
        text: String,
        confidence: Double,
        boundingBox: NormalizedRect,
        position: Int
    ) {
        self.id = id
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox
        self.position = position
    }
}

/// OCR 服务可能抛出的错误。
enum OCRError: LocalizedError, Equatable {
    case platformUnavailable
    case imageNotFound(URL)
    case imageDecodingFailed(URL)

    var errorDescription: String? {
        switch self {
        case .platformUnavailable:
            return "当前平台不支持 OCR 识别。"
        case let .imageNotFound(url):
            return "找不到图片文件：\(url.lastPathComponent)"
        case let .imageDecodingFailed(url):
            return "图片解码失败：\(url.lastPathComponent)"
        }
    }
}