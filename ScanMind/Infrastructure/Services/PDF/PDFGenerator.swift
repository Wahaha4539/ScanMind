import Foundation

#if canImport(UIKit)
import UIKit
#endif

/// 将扫描图片合成为本地 PDF 的生成器。
///
/// 输入为已经按页面顺序排列的本地图片 URL，输出为可直接保存到 `FileStore` 的 PDF 二进制数据。
/// 默认使用平衡压缩策略：限制长边像素并重新编码为 JPEG，避免扫描原图直接进入 PDF 导致文件过大。
struct PDFGenerator {
    private let compression: PDFImageCompressionConfiguration

    /// 创建 PDF 生成器。
    ///
    /// - Parameter compression: PDF 内图片压缩配置。默认值兼顾体积与文字可读性。
    init(compression: PDFImageCompressionConfiguration = .balanced) {
        self.compression = compression
    }

    /// 生成 PDF 所需的单页输入。
    struct Page: Sendable, Equatable {
        let imageURL: URL

        /// 创建 PDF 页面输入。
        ///
        /// - Parameter imageURL: 本地扫描图片地址。生成器会同步读取该文件。
        init(imageURL: URL) {
            self.imageURL = imageURL
        }
    }

    /// 将多张图片按传入顺序合成为一个 PDF。
    ///
    /// - Parameter pages: 已按最终页码排序的图片列表。
    /// - Returns: PDF 文件数据。
    /// - Throws: 当页面为空、平台不支持、图片读取失败或 PDF 渲染失败时抛出 `PDFGenerationError`。
    func generate(from pages: [Page]) throws -> Data {
        guard !pages.isEmpty else {
            throw PDFGenerationError.emptyPages
        }

#if canImport(UIKit)
        let pdfData = NSMutableData()
        UIGraphicsBeginPDFContextToData(pdfData, .zero, nil)

        do {
            for (index, page) in pages.enumerated() {
                guard let image = UIImage(contentsOfFile: page.imageURL.path) else {
                    throw PDFGenerationError.imageLoadingFailed(pageIndex: index, url: page.imageURL)
                }

                let pdfImage = try compressedImage(from: image, pageIndex: index)
                let pageSize = try pdfPageSize(for: pdfImage, pageIndex: index)
                let pageRect = CGRect(origin: .zero, size: pageSize)
                UIGraphicsBeginPDFPageWithInfo(pageRect, nil)

                // 使用 aspect-fit 绘制，避免横向票据或竖向文档被拉伸导致文字变形。
                pdfImage.draw(in: aspectFitRect(for: pdfImage.size, in: pageRect))
            }
        } catch {
            UIGraphicsEndPDFContext()
            throw error
        }

        UIGraphicsEndPDFContext()

        guard pdfData.length > 0 else {
            throw PDFGenerationError.renderingFailed
        }
        return pdfData as Data
#else
        throw PDFGenerationError.platformUnavailable
#endif
    }

#if canImport(UIKit)
    /// 生成用于嵌入 PDF 的压缩图片。
    ///
    /// 先按长边限制缩放，再用 JPEG 重新编码；这样可以同时降低像素数量和图片编码体积。
    private func compressedImage(from image: UIImage, pageIndex: Int) throws -> UIImage {
        let resizedImage = try resizedImageIfNeeded(image, pageIndex: pageIndex)
        guard let data = resizedImage.jpegData(compressionQuality: CGFloat(compression.jpegCompressionQuality)),
              let compressedImage = UIImage(data: data) else {
            throw PDFGenerationError.imageCompressionFailed(pageIndex: pageIndex)
        }

        return compressedImage
    }

    /// 按配置的最大长边像素缩小图片，已在阈值内的图片保持原尺寸。
    private func resizedImageIfNeeded(_ image: UIImage, pageIndex: Int) throws -> UIImage {
        guard image.size.width > 0, image.size.height > 0 else {
            throw PDFGenerationError.invalidImageSize(pageIndex: pageIndex)
        }

        let maxImageDimension = max(image.size.width, image.size.height)
        let maxAllowedDimension = CGFloat(compression.maxPixelDimension)
        guard maxImageDimension > maxAllowedDimension else {
            return image
        }

        let scale = maxAllowedDimension / maxImageDimension
        let targetSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { context in
            // JPEG 不支持透明通道，先填白色可避免导入透明图片时背景变黑。
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    /// 计算 PDF 页面尺寸。
    ///
    /// PDF 坐标使用 point；这里沿用源图像的 point 尺寸，让生成结果保留原始扫描宽高比。
    private func pdfPageSize(for image: UIImage, pageIndex: Int) throws -> CGSize {
        guard image.size.width > 0, image.size.height > 0 else {
            throw PDFGenerationError.invalidImageSize(pageIndex: pageIndex)
        }

        return image.size
    }

    /// 计算在 PDF 页面内等比居中的绘制区域。
    private func aspectFitRect(for imageSize: CGSize, in pageRect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return pageRect
        }

        let scale = min(pageRect.width / imageSize.width, pageRect.height / imageSize.height)
        let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let origin = CGPoint(
            x: pageRect.midX - drawSize.width / 2,
            y: pageRect.midY - drawSize.height / 2
        )
        return CGRect(origin: origin, size: drawSize)
    }
#endif
}

/// PDF 内图片压缩配置。
///
/// - `maxPixelDimension` 控制长边最大像素，降低超大扫描图对 PDF 体积和内存的影响。
/// - `jpegCompressionQuality` 控制 JPEG 重新编码质量，取值会被夹到 0.1...1.0，避免误传 0 导致文字不可读。
struct PDFImageCompressionConfiguration: Sendable, Equatable {
    var maxPixelDimension: Double
    var jpegCompressionQuality: Double

    /// MVP 默认压缩策略。
    ///
    /// 2200px 长边通常足够保留票据、合同等文字可读性，同时显著小于相机原图尺寸。
    static let balanced = PDFImageCompressionConfiguration(maxPixelDimension: 2_200, jpegCompressionQuality: 0.82)

    /// 创建图片压缩配置。
    ///
    /// - Parameters:
    ///   - maxPixelDimension: PDF 内图片长边最大像素。
    ///   - jpegCompressionQuality: JPEG 质量，传入值会被限制到 0.1...1.0。
    init(maxPixelDimension: Double, jpegCompressionQuality: Double) {
        self.maxPixelDimension = max(1, maxPixelDimension)
        self.jpegCompressionQuality = min(max(jpegCompressionQuality, 0.1), 1)
    }
}

/// PDF 生成失败原因。
enum PDFGenerationError: LocalizedError, Equatable {
    case platformUnavailable
    case emptyPages
    case imageLoadingFailed(pageIndex: Int, url: URL)
    case imageCompressionFailed(pageIndex: Int)
    case invalidImageSize(pageIndex: Int)
    case renderingFailed

    var errorDescription: String? {
        switch self {
        case .platformUnavailable:
            return "当前平台不支持生成 PDF。"
        case .emptyPages:
            return "没有可用于生成 PDF 的页面。"
        case let .imageLoadingFailed(pageIndex, _):
            return "第 \(pageIndex + 1) 页图片读取失败，无法生成 PDF。"
        case let .imageCompressionFailed(pageIndex):
            return "第 \(pageIndex + 1) 页图片压缩失败，无法生成 PDF。"
        case let .invalidImageSize(pageIndex):
            return "第 \(pageIndex + 1) 页图片尺寸无效，无法生成 PDF。"
        case .renderingFailed:
            return "PDF 渲染失败。"
        }
    }
}