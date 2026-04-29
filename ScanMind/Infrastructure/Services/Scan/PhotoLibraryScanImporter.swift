import Foundation
import PhotosUI

#if canImport(UIKit)
import UIKit
#endif

/// 相册图片导入器。
///
/// 将 `PhotosPicker` 选择的图片读取为临时 JPEG 文件，并转换成现有确认页可直接消费的
/// `ScanCaptureResult`。该类型只负责临时采集结果，不写数据库，也不移动到永久 FileStore。
struct PhotoLibraryScanImporter {
    private let temporaryDirectory: URL
    private let fileManager: FileManager
    private let jpegCompressionQuality: Double

    /// 创建相册导入器。
    ///
    /// - Parameters:
    ///   - temporaryDirectory: 相册导入图片的临时写入目录。
    ///   - fileManager: 文件系统依赖，便于后续测试替换。
    ///   - jpegCompressionQuality: 临时 JPEG 压缩质量。
    init(
        temporaryDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ScanMindPhotoImports",
            isDirectory: true
        ),
        fileManager: FileManager = .default,
        jpegCompressionQuality: Double = 0.9
    ) {
        self.temporaryDirectory = temporaryDirectory
        self.fileManager = fileManager
        self.jpegCompressionQuality = jpegCompressionQuality
    }

    /// 读取相册选择项并生成临时扫描结果。
    ///
    /// - Parameter items: `PhotosPicker` 返回的用户选择项，顺序会保留为页面顺序。
    /// - Returns: 可进入 `ScanConfirmationView` 的扫描结果。
    /// - Throws: 图片读取、解码、JPEG 编码或文件写入失败时抛出 `PhotoLibraryImportError` 或底层文件错误。
    func importItems(_ items: [PhotosPickerItem]) async throws -> ScanCaptureResult {
        guard !items.isEmpty else { throw PhotoLibraryImportError.noSelection }

        try fileManager.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

        let documentID = UUID()
        var pages: [ScannedPage] = []
        pages.reserveCapacity(items.count)

        for (pageIndex, item) in items.enumerated() {
            let imageData = try await loadImageData(from: item, pageIndex: pageIndex)
            let importedImage = try decodeImage(from: imageData, pageIndex: pageIndex)
            let jpegData = try encodeJPEG(from: importedImage, pageIndex: pageIndex)
            let fileURL = temporaryDirectory.appendingPathComponent(
                "\(documentID.uuidString)-photo-\(pageIndex + 1).jpg"
            )

            try jpegData.write(to: fileURL, options: .atomic)

            pages.append(
                ScannedPage(
                    imageURL: fileURL,
                    metadata: importedImage.metadata,
                    pageIndex: pageIndex
                )
            )
        }

        return ScanCaptureResult(id: documentID, pages: pages, source: .photoLibrary)
    }

    /// 从选择项读取原始图片数据。
    ///
    /// PhotosPicker 可能返回 HEIC/PNG/JPEG 等格式；这里先保留原始 data，再统一转码成 JPEG，
    /// 避免确认页和后续 PDF 生成流程需要处理多种图片格式。
    private func loadImageData(from item: PhotosPickerItem, pageIndex: Int) async throws -> Data {
        guard let data = try await item.loadTransferable(type: Data.self) else {
            throw PhotoLibraryImportError.imageLoadingFailed(pageIndex: pageIndex)
        }
        return data
    }

    /// 解码图片并提取像素尺寸。
    private func decodeImage(from data: Data, pageIndex: Int) throws -> ImportedPhotoImage {
#if canImport(UIKit)
        guard let image = UIImage(data: data) else {
            throw PhotoLibraryImportError.imageDecodingFailed(pageIndex: pageIndex)
        }

        let metadata = PageImageMetadata(
            width: Double(image.size.width * image.scale),
            height: Double(image.size.height * image.scale)
        )
        return ImportedPhotoImage(image: image, metadata: metadata)
#else
        throw PhotoLibraryImportError.platformUnavailable
#endif
    }

    /// 将图片统一编码为 JPEG，保证确认页读取路径与扫描服务输出保持一致。
    private func encodeJPEG(from importedImage: ImportedPhotoImage, pageIndex: Int) throws -> Data {
#if canImport(UIKit)
        guard let data = importedImage.image.jpegData(compressionQuality: CGFloat(jpegCompressionQuality)) else {
            throw PhotoLibraryImportError.imageEncodingFailed(pageIndex: pageIndex)
        }
        return data
#else
        throw PhotoLibraryImportError.platformUnavailable
#endif
    }
}

/// 相册导入流程的用户可读错误。
enum PhotoLibraryImportError: LocalizedError, Equatable {
    case noSelection
    case platformUnavailable
    case imageLoadingFailed(pageIndex: Int)
    case imageDecodingFailed(pageIndex: Int)
    case imageEncodingFailed(pageIndex: Int)

    var errorDescription: String? {
        switch self {
        case .noSelection:
            return "未选择任何图片。"
        case .platformUnavailable:
            return "当前平台不支持相册图片导入。"
        case let .imageLoadingFailed(pageIndex):
            return "第 \(pageIndex + 1) 张图片读取失败。"
        case let .imageDecodingFailed(pageIndex):
            return "第 \(pageIndex + 1) 张图片无法解码。"
        case let .imageEncodingFailed(pageIndex):
            return "第 \(pageIndex + 1) 张图片编码失败。"
        }
    }
}

/// 已解码图片及其领域层需要的元数据。
#if canImport(UIKit)
private struct ImportedPhotoImage {
    let image: UIImage
    let metadata: PageImageMetadata
}
#else
private struct ImportedPhotoImage {
    let metadata: PageImageMetadata
}
#endif