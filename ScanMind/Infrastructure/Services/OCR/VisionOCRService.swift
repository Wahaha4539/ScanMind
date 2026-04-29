import Foundation

#if canImport(Vision) && canImport(UIKit)
import ImageIO
import UIKit
import Vision

/// 基于 Apple Vision 的 OCR 服务。
///
/// 识别在后台任务中执行，避免调用方从主线程触发时阻塞 UI。
final class VisionOCRService: OCRService {
    init() {}

    func recognizeText(in page: OCRInputPage, configuration: OCRConfiguration = .init()) async throws -> OCRResult {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try Self.performRecognition(page: page, configuration: configuration)
        }.value
    }

    /// 执行同步 Vision 识别流程。
    ///
    /// 副作用：读取本地图片文件；不写入数据库或修改图片。
    private static func performRecognition(page: OCRInputPage, configuration: OCRConfiguration) throws -> OCRResult {
        let image = try loadImage(from: page.imageURL)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = configuration.quality.visionRecognitionLevel
        request.recognitionLanguages = configuration.recognitionLanguages
        request.usesLanguageCorrection = configuration.usesLanguageCorrection
        request.minimumTextHeight = Float(configuration.minimumTextHeight)

        let handler = VNImageRequestHandler(
            cgImage: image.cgImage,
            orientation: image.orientation,
            options: [:]
        )
        try handler.perform([request])

        let blocks = (request.results ?? []).enumerated().compactMap { index, observation -> OCRTextBlockResult? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let confidence = Double(candidate.confidence)
            let boundingBox = NormalizedRect(observation.boundingBox)
            let line = OCRTextLineResult(
                text: candidate.string,
                confidence: confidence,
                boundingBox: boundingBox,
                position: 0
            )

            return OCRTextBlockResult(
                text: candidate.string,
                confidence: confidence,
                boundingBox: boundingBox,
                position: index,
                lines: [line]
            )
        }

        let fullText = blocks.map(\.text).joined(separator: "\n")
        let averageConfidence = blocks.isEmpty
            ? 0
            : blocks.map(\.confidence).reduce(0, +) / Double(blocks.count)

        return OCRResult(
            pageID: page.id,
            fullText: fullText,
            blocks: blocks,
            averageConfidence: averageConfidence,
            recognizedLanguages: configuration.recognitionLanguages
        )
    }

    /// 从文件系统读取图片并转换为 Vision 可处理的 CGImage。
    ///
    /// 使用 ImageIO 按需生成缩略图，避免超大扫描图整张解码进内存导致 OCR 队列峰值过高。
    private static func loadImage(from url: URL) throws -> LoadedImage {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw OCRError.imageNotFound(url)
        }

        guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, imageSourceOptions) else {
            throw OCRError.imageDecodingFailed(url)
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: 2_400
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbnailOptions as CFDictionary) else {
            throw OCRError.imageDecodingFailed(url)
        }

        // `kCGImageSourceCreateThumbnailWithTransform` 已经把 EXIF 方向应用到缩略图，传给 Vision 时使用 `.up`。
        return LoadedImage(cgImage: cgImage, orientation: .up)
    }

    /// ImageIO 读取选项。
    ///
    /// 延迟缓存可以降低仅检查元数据或生成缩略图时的内存峰值，适合多页 OCR 并发场景。
    private static var imageSourceOptions: CFDictionary {
        [kCGImageSourceShouldCache: false] as CFDictionary
    }
}

/// Vision 识别所需的图像载体。
private struct LoadedImage {
    let cgImage: CGImage
    let orientation: CGImagePropertyOrientation
}

private extension OCRRecognitionQuality {
    /// 将领域层识别质量映射到 Vision 枚举。
    var visionRecognitionLevel: VNRequestTextRecognitionLevel {
        switch self {
        case .fast:
            return .fast
        case .accurate:
            return .accurate
        }
    }
}

private extension CGImagePropertyOrientation {
    /// 将 UIKit 图片方向映射为 Vision/ImageIO 方向。
    init(uiImageOrientation: UIImage.Orientation) {
        switch uiImageOrientation {
        case .up:
            self = .up
        case .down:
            self = .down
        case .left:
            self = .left
        case .right:
            self = .right
        case .upMirrored:
            self = .upMirrored
        case .downMirrored:
            self = .downMirrored
        case .leftMirrored:
            self = .leftMirrored
        case .rightMirrored:
            self = .rightMirrored
        @unknown default:
            self = .up
        }
    }
}

private extension NormalizedRect {
    /// 从 Vision 的归一化 CGRect 创建领域坐标。
    init(_ rect: CGRect) {
        self.init(
            x: Double(rect.origin.x),
            y: Double(rect.origin.y),
            width: Double(rect.size.width),
            height: Double(rect.size.height)
        )
    }
}
#else
/// 非 Vision/ UIKit 平台的占位 OCR 服务。
final class VisionOCRService: OCRService {
    init() {}

    func recognizeText(in page: OCRInputPage, configuration: OCRConfiguration = .init()) async throws -> OCRResult {
        throw OCRError.platformUnavailable
    }
}
#endif