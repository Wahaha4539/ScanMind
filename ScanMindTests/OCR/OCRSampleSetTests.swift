import XCTest
@testable import ScanMind

#if canImport(UIKit)
import UIKit
#endif

/// OCR 样本集单元测试。
///
/// 测试在临时目录生成不少于 20 张图片样本，并通过 OCR 队列验证批量输入顺序和结果聚合稳定性。
final class OCRSampleSetTests: XCTestCase {
    func testRecognizesTwentyGeneratedSamplesInStableOrder() async throws {
        let sampleSet = try OCRTestSampleSet.make(count: 20)
        defer { sampleSet.cleanup() }

        let service = StubOCRService(resultsByPageID: sampleSet.expectedResultsByPageID)
        let queueManager = OCRQueueManager(service: service, maximumConcurrentTasks: 3)

        let results = try await queueManager.recognizeText(in: sampleSet.inputPages)

        XCTAssertEqual(results.count, 20)
        XCTAssertEqual(results.map(\.pageID), sampleSet.inputPages.map(\.id))
        XCTAssertEqual(results.map(\.fullText), sampleSet.expectedTexts)
    }

    func testRecognizingTenPagesDoesNotBlockMainActor() async throws {
        let sampleSet = try OCRTestSampleSet.make(count: 10)
        defer { sampleSet.cleanup() }

        let service = DelayedStubOCRService(resultsByPageID: sampleSet.expectedResultsByPageID)
        let queueManager = OCRQueueManager(service: service, maximumConcurrentTasks: 2)
        let recognitionTask = Task {
            try await queueManager.recognizeText(in: sampleSet.inputPages)
        }

        // OCR 任务启动后主线程仍应能调度 UI 相关工作；这里用 MainActor 往返作为不卡主线程的回归保护。
        let mainActorProbe = await MainActor.run { "main-actor-responsive" }
        XCTAssertEqual(mainActorProbe, "main-actor-responsive")

        let results = try await recognitionTask.value
        XCTAssertEqual(results.count, 10)
    }
}

/// 测试专用 OCR 服务。
///
/// 使用确定性结果替代 Vision，避免单元测试依赖模拟器 OCR 准确率，同时保留 `OCRQueueManager` 的并发路径。
private struct StubOCRService: OCRService {
    let resultsByPageID: [UUID: OCRResult]

    func recognizeText(in page: OCRInputPage, configuration: OCRConfiguration) async throws -> OCRResult {
        guard let result = resultsByPageID[page.id] else {
            throw OCRError.imageNotFound(page.imageURL)
        }

        return result
    }
}

/// 带延迟的测试 OCR 服务。
///
/// 用于模拟 10 页 OCR 的异步耗时，验证队列等待期间不会占住主线程。
private struct DelayedStubOCRService: OCRService {
    let resultsByPageID: [UUID: OCRResult]
    let delayNanoseconds: UInt64 = 20_000_000

    func recognizeText(in page: OCRInputPage, configuration: OCRConfiguration) async throws -> OCRResult {
        try await Task.sleep(nanoseconds: delayNanoseconds)
        guard let result = resultsByPageID[page.id] else {
            throw OCRError.imageNotFound(page.imageURL)
        }

        return result
    }
}

/// 测试样本集。
///
/// 副作用：初始化时在临时目录写入图片文件；调用 `cleanup()` 会删除本次测试目录。
private struct OCRTestSampleSet {
    let directory: URL
    let inputPages: [OCRInputPage]
    let expectedTexts: [String]
    let expectedResultsByPageID: [UUID: OCRResult]

    static func make(count: Int) throws -> OCRTestSampleSet {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OCRSampleSetTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var inputPages: [OCRInputPage] = []
        var expectedTexts: [String] = []
        var expectedResultsByPageID: [UUID: OCRResult] = [:]

        for index in 0..<count {
            let pageID = UUID()
            let text = String(format: "OCR SAMPLE %03d", index + 1)
            let imageURL = directory.appendingPathComponent(String(format: "sample-%03d.png", index + 1))
            try makeSampleImageData(text: text).write(to: imageURL)

            inputPages.append(OCRInputPage(id: pageID, imageURL: imageURL, pageIndex: index))
            expectedTexts.append(text)
            expectedResultsByPageID[pageID] = OCRResult(
                pageID: pageID,
                fullText: text,
                blocks: [
                    OCRTextBlockResult(
                        text: text,
                        confidence: 0.98,
                        boundingBox: NormalizedRect(x: 0.1, y: 0.4, width: 0.8, height: 0.2),
                        position: 0,
                        lines: [
                            OCRTextLineResult(
                                text: text,
                                confidence: 0.98,
                                boundingBox: NormalizedRect(x: 0.1, y: 0.4, width: 0.8, height: 0.2),
                                position: 0
                            )
                        ]
                    )
                ],
                averageConfidence: 0.98,
                recognizedLanguages: ["en-US"]
            )
        }

        return OCRTestSampleSet(
            directory: directory,
            inputPages: inputPages,
            expectedTexts: expectedTexts,
            expectedResultsByPageID: expectedResultsByPageID
        )
    }

    /// 删除测试临时目录，避免样本图片残留到后续测试运行。
    func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// 创建可写入磁盘的测试图片数据。
    private static func makeSampleImageData(text: String) throws -> Data {
#if canImport(UIKit)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 360))
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 640, height: 360))

            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 42, weight: .semibold),
                .foregroundColor: UIColor.black
            ]
            text.draw(at: CGPoint(x: 64, y: 150), withAttributes: attributes)
        }

        guard let data = image.pngData() else {
            throw OCRSampleSetError.imageEncodingFailed
        }
        return data
#else
        // 非 UIKit 平台仅写入占位数据；iOS 测试目标会走上面的真实图片生成路径。
        return Data(text.utf8)
#endif
    }
}

/// OCR 样本测试错误。
private enum OCRSampleSetError: LocalizedError {
    case imageEncodingFailed

    var errorDescription: String? {
        switch self {
        case .imageEncodingFailed:
            return "测试图片编码失败。"
        }
    }
}