import XCTest
@testable import ScanMind

#if canImport(UIKit)
import UIKit
#endif

#if canImport(PDFKit) && canImport(UIKit)
import PDFKit
#endif

/// 大文档 PDF 测试。
///
/// 使用 L-01 样本集中 `pageCount == 20` 的样本文档作为入口，验证 20 页图片可以合成为 PDF，
/// 并在支持 PDFKit 的平台上读取生成文件确认页数，防止大文档保存链路出现明显回归。
final class LargeDocumentPDFTests: XCTestCase {
    func testTwentyPagePDFGenerationFromQualitySample() throws {
        let sample = try XCTUnwrap(QualitySampleDocumentSet.samples.first { $0.pageCount == 20 })
        XCTAssertEqual(sample.pageCount, 20)

#if canImport(UIKit)
        let fixture = try LargeDocumentPDFFixture.make(pageCount: sample.pageCount)
        defer { fixture.cleanup() }

        let pages = fixture.imageURLs.map { PDFGenerator.Page(imageURL: $0) }
        let pdfData = try PDFGenerator().generate(from: pages)

        XCTAssertGreaterThan(pdfData.count, 0)
        XCTAssertLessThan(pdfData.count, 20_000_000)

#if canImport(PDFKit)
        let pdfURL = fixture.directory.appendingPathComponent("large-document-20-pages.pdf")
        try pdfData.write(to: pdfURL)
        let pdfDocument = try XCTUnwrap(PDFDocument(url: pdfURL))
        XCTAssertEqual(pdfDocument.pageCount, sample.pageCount)
#endif
#else
        // Windows/Linux 静态环境无法使用 UIKit 生成图片；这里保留样本选择校验，真实 PDF 生成在 iOS 测试执行。
        XCTAssertEqual(sample.pageCount, 20)
#endif
    }
}

#if canImport(UIKit)
/// 20 页 PDF 测试夹具。
private struct LargeDocumentPDFFixture {
    let directory: URL
    let imageURLs: [URL]

    /// 创建指定页数的临时图片集合。
    ///
    /// 副作用：在系统临时目录写入 JPEG 文件；调用 `cleanup()` 后会删除整个测试目录。
    static func make(pageCount: Int) throws -> LargeDocumentPDFFixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LargeDocumentPDFTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let imageURLs = try (0..<pageCount).map { pageIndex -> URL in
            let imageURL = directory.appendingPathComponent(String(format: "page-%03d.jpg", pageIndex + 1))
            try makePageImageData(pageIndex: pageIndex, pageCount: pageCount).write(to: imageURL)
            return imageURL
        }

        return LargeDocumentPDFFixture(directory: directory, imageURLs: imageURLs)
    }

    /// 删除测试临时目录，避免大文档图片和 PDF 残留。
    func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// 创建单页测试图片数据。
    ///
    /// 使用中等尺寸和少量文本，既能覆盖 PDF 合成路径，又避免测试运行产生过大的临时文件。
    private static func makePageImageData(pageIndex: Int, pageCount: Int) throws -> Data {
        let size = CGSize(width: 900, height: 1_260)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))

            UIColor.systemGray5.setFill()
            context.fill(CGRect(x: 48, y: 48, width: 804, height: 1_164))

            let title = String(format: "ScanMind Large PDF Page %02d/%02d", pageIndex + 1, pageCount)
            let body = "合同 协议 甲方 乙方 条款 测试页面 \(pageIndex + 1) 金额 ￥128.00"
            draw(text: title, fontSize: 46, rect: CGRect(x: 84, y: 120, width: 732, height: 80))
            draw(text: body, fontSize: 34, rect: CGRect(x: 84, y: 260, width: 732, height: 180))
            draw(text: "20 页 PDF 大文档测试", fontSize: 30, rect: CGRect(x: 84, y: 1_080, width: 732, height: 70))
        }

        guard let data = image.jpegData(compressionQuality: 0.78) else {
            throw LargeDocumentPDFError.imageEncodingFailed(pageIndex: pageIndex)
        }
        return data
    }

    /// 在图片指定区域绘制文本。
    private static func draw(text: String, fontSize: CGFloat, rect: CGRect) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraphStyle
        ]
        text.draw(in: rect, withAttributes: attributes)
    }
}

/// 大文档 PDF 夹具错误。
private enum LargeDocumentPDFError: LocalizedError {
    case imageEncodingFailed(pageIndex: Int)

    var errorDescription: String? {
        switch self {
        case let .imageEncodingFailed(pageIndex):
            return "第 \(pageIndex + 1) 页大文档测试图片编码失败。"
        }
    }
}
#endif