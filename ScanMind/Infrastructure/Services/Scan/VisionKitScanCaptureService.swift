import Foundation

#if canImport(VisionKit) && canImport(UIKit)
import ObjectiveC
import UIKit
import VisionKit

private var documentCameraDelegateKey: UInt8 = 0

/// 基于 VisionKit 的文档扫描服务。
///
/// 该实现会展示 `VNDocumentCameraViewController`，并把扫描出的页面保存为临时 JPEG 文件。
@MainActor
final class VisionKitScanCaptureService: NSObject, ScanCaptureService {
    private weak var presenter: UIViewController?
    private let temporaryDirectory: URL
    private let fileManager: FileManager

    /// 创建 VisionKit 扫描服务。
    ///
    /// - Parameters:
    ///   - presenter: 用于展示系统扫描界面的控制器。
    ///   - temporaryDirectory: 扫描图片写入目录。
    ///   - fileManager: 文件系统依赖，便于测试替换。
    init(
        presenter: UIViewController?,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("ScanMindScans", isDirectory: true),
        fileManager: FileManager = .default
    ) {
        self.presenter = presenter
        self.temporaryDirectory = temporaryDirectory
        self.fileManager = fileManager
    }

    func isAvailable() -> Bool {
        VNDocumentCameraViewController.isSupported
    }

    func startScan(configuration: ScanCaptureConfiguration = .init()) async throws -> ScanCaptureResult {
        guard isAvailable() else { throw ScanCaptureError.platformUnavailable }
        guard let presenter else { throw ScanCaptureError.presenterUnavailable }

        return try await withCheckedThrowingContinuation { continuation in
            let controller = VNDocumentCameraViewController()
            let delegate = DocumentCameraDelegate(
                configuration: configuration,
                temporaryDirectory: temporaryDirectory,
                fileManager: fileManager,
                continuation: continuation
            )

            controller.delegate = delegate

            // VNDocumentCameraViewController 的 delegate 是弱引用，需要关联对象保活到扫描结束。
            objc_setAssociatedObject(
                controller,
                &documentCameraDelegateKey,
                delegate,
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )

            presenter.present(controller, animated: true)
        }
    }
}

/// VisionKit 回调桥接器。
///
/// 负责把 delegate 回调转换成 async/await，并在结束时释放关联对象。
@MainActor
private final class DocumentCameraDelegate: NSObject, VNDocumentCameraViewControllerDelegate {
    private let configuration: ScanCaptureConfiguration
    private let temporaryDirectory: URL
    private let fileManager: FileManager
    private var continuation: CheckedContinuation<ScanCaptureResult, Error>?

    init(
        configuration: ScanCaptureConfiguration,
        temporaryDirectory: URL,
        fileManager: FileManager,
        continuation: CheckedContinuation<ScanCaptureResult, Error>
    ) {
        self.configuration = configuration
        self.temporaryDirectory = temporaryDirectory
        self.fileManager = fileManager
        self.continuation = continuation
    }

    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
        finish(controller, result: .failure(ScanCaptureError.cancelled))
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
        finish(controller, result: .failure(error))
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
        do {
            let result = try persist(scan: scan)
            finish(controller, result: .success(result))
        } catch {
            finish(controller, result: .failure(error))
        }
    }

    /// 将 VisionKit 返回的页面写入临时目录。
    ///
    /// 副作用：创建目录并写入 JPEG 文件；不会写入数据库。
    private func persist(scan: VNDocumentCameraScan) throws -> ScanCaptureResult {
        try fileManager.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: true
        )

        let documentID = UUID()
        var pages: [ScannedPage] = []

        for pageIndex in 0..<scan.pageCount {
            let image = scan.imageOfPage(at: pageIndex)
            guard let data = image.jpegData(compressionQuality: CGFloat(configuration.jpegCompressionQuality)) else {
                throw ScanCaptureError.imageEncodingFailed(pageIndex: pageIndex)
            }

            let fileURL = temporaryDirectory.appendingPathComponent(
                "\(documentID.uuidString)-page-\(pageIndex + 1).jpg"
            )
            try data.write(to: fileURL, options: .atomic)

            let metadata = PageImageMetadata(
                width: Double(image.size.width * image.scale),
                height: Double(image.size.height * image.scale)
            )
            pages.append(
                ScannedPage(
                    imageURL: fileURL,
                    metadata: metadata,
                    pageIndex: pageIndex
                )
            )
        }

        return ScanCaptureResult(id: documentID, pages: pages)
    }

    /// 完成 async continuation，并关闭系统扫描界面。
    private func finish(_ controller: VNDocumentCameraViewController, result: Result<ScanCaptureResult, Error>) {
        guard let continuation else { return }
        self.continuation = nil

        controller.dismiss(animated: true) {
            switch result {
            case let .success(scanResult):
                continuation.resume(returning: scanResult)
            case let .failure(error):
                continuation.resume(throwing: error)
            }

            objc_setAssociatedObject(
                controller,
                &documentCameraDelegateKey,
                nil,
                .OBJC_ASSOCIATION_ASSIGN
            )
        }
    }
}
#else
/// 非 iOS/VisionKit 平台的占位扫描服务。
@MainActor
final class VisionKitScanCaptureService: ScanCaptureService {
    init(presenter: Any? = nil) {}

    func isAvailable() -> Bool {
        false
    }

    func startScan(configuration: ScanCaptureConfiguration = .init()) async throws -> ScanCaptureResult {
        throw ScanCaptureError.platformUnavailable
    }
}
#endif