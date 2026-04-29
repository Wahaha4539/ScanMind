import Foundation

#if canImport(PDFKit)
import PDFKit
#endif

#if canImport(UIKit)
import UIKit
#endif

/// 文档封面缩略图生成器。
///
/// 输出固定为 200x280 像素 JPEG，适配文档库首页封面比例；当前支持图片和 PDF 首页，后续
/// SaveDocumentUseCase 可复用同一类型为扫描结果生成封面并保存到 FileStore 的 thumb 目录。
struct DocumentThumbnailGenerator {
    private let targetWidth: Double
    private let targetHeight: Double
    private let jpegCompressionQuality: Double

    /// 创建缩略图生成器。
    ///
    /// - Parameters:
    ///   - targetWidth: 输出 JPEG 的像素宽度，默认 200。
    ///   - targetHeight: 输出 JPEG 的像素高度，默认 280。
    ///   - jpegCompressionQuality: JPEG 压缩质量，范围 0...1。
    init(targetWidth: Double = 200, targetHeight: Double = 280, jpegCompressionQuality: Double = 0.82) {
        self.targetWidth = targetWidth
        self.targetHeight = targetHeight
        self.jpegCompressionQuality = jpegCompressionQuality
    }

    /// 从本地图片文件生成固定尺寸缩略图数据。
    ///
    /// - Parameter imageURL: 本地图片文件 URL。
    /// - Returns: 200x280 JPEG 数据。
    /// - Throws: 图片无法读取或 JPEG 编码失败时抛出 `DocumentThumbnailError`。
    func makeImageThumbnailData(from imageURL: URL) throws -> Data {
#if canImport(UIKit)
        guard let image = UIImage(contentsOfFile: imageURL.path) else {
            throw DocumentThumbnailError.imageLoadingFailed
        }
        return try renderJPEG(from: image)
#else
        throw DocumentThumbnailError.platformUnavailable
#endif
    }

    /// 从 PDF 首页生成固定尺寸缩略图数据。
    ///
    /// - Parameter pdfURL: 本地 PDF 文件 URL。
    /// - Returns: 200x280 JPEG 数据。
    /// - Throws: PDF 无法读取、缺少首页或 JPEG 编码失败时抛出 `DocumentThumbnailError`。
    func makePDFThumbnailData(from pdfURL: URL) throws -> Data {
#if canImport(PDFKit) && canImport(UIKit)
        guard let document = PDFDocument(url: pdfURL) else {
            throw DocumentThumbnailError.pdfLoadingFailed
        }

        guard let firstPage = document.page(at: 0) else {
            throw DocumentThumbnailError.emptyPDF
        }

        let previewImage = firstPage.thumbnail(of: targetSize, for: .mediaBox)
        return try renderJPEG(from: previewImage)
#else
        throw DocumentThumbnailError.platformUnavailable
#endif
    }

#if canImport(UIKit)
    private var targetSize: CGSize {
        CGSize(width: CGFloat(targetWidth), height: CGFloat(targetHeight))
    }

    /// 将任意比例的源图居中绘制到固定画布，避免封面被拉伸变形。
    private func renderJPEG(from image: UIImage) throws -> Data {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let thumbnail = renderer.image { context in
            UIColor.systemBackground.setFill()
            context.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: aspectFitRect(for: image.size, in: targetSize))
        }

        guard let data = thumbnail.jpegData(compressionQuality: CGFloat(jpegCompressionQuality)) else {
            throw DocumentThumbnailError.jpegEncodingFailed
        }
        return data
    }

    /// 计算等比缩放后的居中绘制区域，保留完整文档页面边界。
    private func aspectFitRect(for imageSize: CGSize, in bounds: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(origin: .zero, size: bounds)
        }

        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let origin = CGPoint(
            x: (bounds.width - drawSize.width) / 2,
            y: (bounds.height - drawSize.height) / 2
        )
        return CGRect(origin: origin, size: drawSize)
    }
#endif
}

/// 缩略图生成失败原因。
enum DocumentThumbnailError: LocalizedError, Equatable {
    case platformUnavailable
    case imageLoadingFailed
    case pdfLoadingFailed
    case emptyPDF
    case jpegEncodingFailed

    var errorDescription: String? {
        switch self {
        case .platformUnavailable:
            return "当前平台不支持生成文档缩略图。"
        case .imageLoadingFailed:
            return "无法读取图片文件用于生成缩略图。"
        case .pdfLoadingFailed:
            return "无法读取 PDF 文件用于生成缩略图。"
        case .emptyPDF:
            return "PDF 文件没有可用于生成缩略图的页面。"
        case .jpegEncodingFailed:
            return "缩略图 JPEG 编码失败。"
        }
    }
}