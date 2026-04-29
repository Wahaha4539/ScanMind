import XCTest
@testable import ScanMind

#if canImport(Vision) && canImport(UIKit)
import UIKit
#endif

/// OCR 准确率测试。
///
/// 测试内容分两层：先用确定性样本验证准确率评分与阈值逻辑，再在支持 Vision/UIKit 的平台上
/// 对生成图片执行一次真实 OCR 冒烟测试，避免当前 Windows 环境无法直接运行 Vision 时阻塞基础回归。
final class OCRAccuracyTests: XCTestCase {
    func testAccuracyScorerAllowsMinorOCRNoise() {
        let expected = "增值税发票 金额 128.00 ScanMind"
        let recognized = "增值税发票 金額 128.00 ScanMlnd"

        let accuracy = OCRAccuracyScorer.characterAccuracy(expected: expected, recognized: recognized)

        XCTAssertGreaterThanOrEqual(accuracy, 0.90)
        XCTAssertLessThan(accuracy, 1.0)
    }

    func testQualitySampleSetMeetsSimulatedOCRAccuracyBaseline() async throws {
        let cases = OCRAccuracyEvaluationCase.makeCases(from: Array(QualitySampleDocumentSet.samples.prefix(60)))
        let service = DeterministicAccuracyOCRService(
            recognizedTextByPageID: Dictionary(uniqueKeysWithValues: cases.map { ($0.inputPage.id, $0.recognizedText) })
        )
        let queueManager = OCRQueueManager(service: service, maximumConcurrentTasks: 4)

        let results = try await queueManager.recognizeText(in: cases.map(\.inputPage))
        let report = OCRAccuracyReport.evaluate(
            expectedTextByPageID: Dictionary(uniqueKeysWithValues: cases.map { ($0.inputPage.id, $0.expectedText) }),
            results: results
        )

        XCTAssertEqual(report.sampleCount, cases.count)
        XCTAssertGreaterThanOrEqual(report.averageCharacterAccuracy, 0.96)
        XCTAssertGreaterThanOrEqual(report.minimumCharacterAccuracy, 0.90)
    }

#if canImport(Vision) && canImport(UIKit)
    func testGeneratedImageOCRAccuracyWithVisionWhenAvailable() async throws {
        let fixture = try VisionOCRAccuracyFixture.make()
        defer { fixture.cleanup() }

        let result = try await VisionOCRService().recognizeText(in: fixture.inputPage)
        let accuracy = OCRAccuracyScorer.characterAccuracy(
            expected: fixture.expectedText,
            recognized: result.fullText
        )

        XCTAssertGreaterThanOrEqual(accuracy, 0.70)
    }
#endif
}

/// OCR 准确率评分器。
///
/// 当前采用字符级编辑距离作为基础指标，并在评分前忽略空白、常见标点和符号差异，
/// 让换行、空格和中英文标点差异不会过度影响 OCR 准确率判断。
struct OCRAccuracyScorer {
    /// 计算字符级准确率，返回 0...1。
    static func characterAccuracy(expected: String, recognized: String) -> Double {
        let expectedCharacters = normalizedCharacters(expected)
        let recognizedCharacters = normalizedCharacters(recognized)

        guard !expectedCharacters.isEmpty else {
            return recognizedCharacters.isEmpty ? 1 : 0
        }

        let distance = editDistance(expectedCharacters, recognizedCharacters)
        let denominator = max(expectedCharacters.count, recognizedCharacters.count)
        return max(0, 1 - Double(distance) / Double(denominator))
    }

    /// 归一化待比较文本。
    private static func normalizedCharacters(_ text: String) -> [Character] {
        Array(text.lowercased().filter { character in
            !character.unicodeScalars.allSatisfy { scalar in
                CharacterSet.whitespacesAndNewlines.contains(scalar) ||
                    CharacterSet.punctuationCharacters.contains(scalar) ||
                    CharacterSet.symbols.contains(scalar)
            }
        })
    }

    /// 计算 Levenshtein 编辑距离。
    private static func editDistance(_ left: [Character], _ right: [Character]) -> Int {
        guard !left.isEmpty else { return right.count }
        guard !right.isEmpty else { return left.count }

        var previousRow = Array(0...right.count)
        for (leftIndex, leftCharacter) in left.enumerated() {
            var currentRow = [leftIndex + 1] + Array(repeating: 0, count: right.count)

            for (rightIndex, rightCharacter) in right.enumerated() {
                let replacementCost = leftCharacter == rightCharacter ? 0 : 1
                currentRow[rightIndex + 1] = min(
                    previousRow[rightIndex + 1] + 1,
                    currentRow[rightIndex] + 1,
                    previousRow[rightIndex] + replacementCost
                )
            }

            previousRow = currentRow
        }

        return previousRow[right.count]
    }
}

/// 单次 OCR 准确率评估报告。
private struct OCRAccuracyReport {
    let sampleCount: Int
    let averageCharacterAccuracy: Double
    let minimumCharacterAccuracy: Double

    /// 根据 OCR 结果和真值文本生成准确率报告。
    static func evaluate(expectedTextByPageID: [UUID: String], results: [OCRResult]) -> OCRAccuracyReport {
        let scores = results.compactMap { result -> Double? in
            guard let expectedText = expectedTextByPageID[result.pageID] else { return nil }
            return OCRAccuracyScorer.characterAccuracy(expected: expectedText, recognized: result.fullText)
        }

        guard !scores.isEmpty else {
            return OCRAccuracyReport(sampleCount: 0, averageCharacterAccuracy: 0, minimumCharacterAccuracy: 0)
        }

        return OCRAccuracyReport(
            sampleCount: scores.count,
            averageCharacterAccuracy: scores.reduce(0, +) / Double(scores.count),
            minimumCharacterAccuracy: scores.min() ?? 0
        )
    }
}

/// OCR 准确率测试用例。
private struct OCRAccuracyEvaluationCase {
    let inputPage: OCRInputPage
    let expectedText: String
    let recognizedText: String

    /// 从质量样本文档集中提取 OCR 真值，并注入少量确定性识别噪声。
    static func makeCases(from samples: [QualitySampleDocument]) -> [OCRAccuracyEvaluationCase] {
        samples.enumerated().map { index, sample in
            let pageID = UUID()
            let imageURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("ocr-accuracy-\(sample.id).png")

            return OCRAccuracyEvaluationCase(
                inputPage: OCRInputPage(id: pageID, imageURL: imageURL, pageIndex: index),
                expectedText: sample.ocrText,
                recognizedText: noisyOCRText(from: sample.ocrText, index: index)
            )
        }
    }

    /// 生成可重复 OCR 噪声，模拟常见的形近字和空格差异。
    private static func noisyOCRText(from text: String, index: Int) -> String {
        var recognizedText = text

        if index.isMultiple(of: 3) {
            recognizedText = recognizedText.replacingOccurrences(of: "质量样本文档", with: "质量样本文挡")
        }
        if index.isMultiple(of: 5) {
            recognizedText = recognizedText.replacingOccurrences(of: "金额", with: "金額")
        }
        if index.isMultiple(of: 7) {
            recognizedText = recognizedText.replacingOccurrences(of: "页数", with: "页 数")
        }
        if index.isMultiple(of: 11) {
            recognizedText = recognizedText.replacingOccurrences(of: "included", with: "inc1uded")
        }

        return recognizedText
    }
}

/// 返回确定性 OCR 结果的测试服务。
private struct DeterministicAccuracyOCRService: OCRService {
    let recognizedTextByPageID: [UUID: String]

    func recognizeText(in page: OCRInputPage, configuration: OCRConfiguration) async throws -> OCRResult {
        guard let recognizedText = recognizedTextByPageID[page.id] else {
            throw OCRError.imageNotFound(page.imageURL)
        }

        return OCRResult(
            pageID: page.id,
            fullText: recognizedText,
            blocks: [
                OCRTextBlockResult(
                    text: recognizedText,
                    confidence: 0.96,
                    boundingBox: NormalizedRect(x: 0.08, y: 0.12, width: 0.84, height: 0.76),
                    position: 0
                )
            ],
            averageConfidence: 0.96,
            recognizedLanguages: configuration.recognitionLanguages
        )
    }
}

#if canImport(Vision) && canImport(UIKit)
/// Vision OCR 冒烟测试使用的图片夹具。
private struct VisionOCRAccuracyFixture {
    let directory: URL
    let inputPage: OCRInputPage
    let expectedText: String

    /// 生成一张高对比度图片，降低真实 Vision OCR 冒烟测试的环境波动。
    static func make() throws -> VisionOCRAccuracyFixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VisionOCRAccuracyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let expectedText = "SCANMIND OCR ACCURACY 2026 TOTAL 128"
        let imageURL = directory.appendingPathComponent("vision-ocr-accuracy.png")
        try makeImageData(text: expectedText).write(to: imageURL)

        return VisionOCRAccuracyFixture(
            directory: directory,
            inputPage: OCRInputPage(imageURL: imageURL, pageIndex: 0),
            expectedText: expectedText
        )
    }

    /// 删除临时测试图片目录。
    func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// 创建测试图片数据。
    private static func makeImageData(text: String) throws -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1_600, height: 420))
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 420))

            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.alignment = .center
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 72, weight: .bold),
                .foregroundColor: UIColor.black,
                .paragraphStyle: paragraphStyle
            ]
            text.draw(in: CGRect(x: 80, y: 160, width: 1_440, height: 120), withAttributes: attributes)
        }

        guard let data = image.pngData() else {
            throw OCRAccuracyFixtureError.imageEncodingFailed
        }
        return data
    }
}

/// OCR 准确率图片夹具错误。
private enum OCRAccuracyFixtureError: LocalizedError {
    case imageEncodingFailed

    var errorDescription: String? {
        switch self {
        case .imageEncodingFailed:
            return "OCR 准确率测试图片编码失败。"
        }
    }
}
#endif