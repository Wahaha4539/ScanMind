import XCTest
@testable import ScanMind

/// 低端设备性能基线测试。
///
/// 该测试不模拟具体硬件型号，而是构造低端设备更容易出现压力的本地场景：大量文档搜索、
/// OCR 准确率评分和分类批处理。阈值刻意保守，作为明显性能退化的早期预警。
final class LowEndDevicePerformanceTests: XCTestCase {
    func testSearchFilteringBaselineForLowEndDeviceScenario() {
        let referenceDate = Date()
        let documents = makeDocuments(count: 1_200, referenceDate: referenceDate)
        let criteria = DocumentSearchCriteria(
            query: "invoice",
            categoryID: "invoice",
            tagID: nil,
            dateFilter: .last30Days,
            customStartDate: referenceDate,
            customEndDate: referenceDate
        )
        var resultCount = 0

        let elapsed = measureElapsedTime {
            resultCount = documents.filter {
                DocumentSearchMatcher.matches($0, criteria: criteria, referenceDate: referenceDate)
            }.count
        }

        XCTAssertEqual(resultCount, 600)
        XCTAssertLessThan(elapsed, 0.50)
    }

    func testClassificationBatchBaselineForLowEndDeviceScenario() {
        let samples = Array(repeating: QualitySampleDocumentSet.samples, count: 5).flatMap { $0 }
        let classifier = KeywordRuleClassifier()
        var correctCount = 0

        let elapsed = measureElapsedTime {
            correctCount = samples.filter { sample in
                classifier.classify(
                    DocumentClassificationInput(
                        title: sample.title,
                        ocrText: sample.ocrText,
                        createdAt: sample.documentDate,
                        source: sample.source
                    )
                ).categoryID == sample.expectedCategoryID
            }.count
        }

        XCTAssertEqual(correctCount, samples.count)
        XCTAssertLessThan(elapsed, 1.00)
    }

    func testOCRAccuracyScoringBaselineForLowEndDeviceScenario() {
        let pairs = QualitySampleDocumentSet.samples.map { sample in
            (expected: sample.ocrText, recognized: sample.ocrText.replacingOccurrences(of: "金额", with: "金額"))
        }
        var averageAccuracy = 0.0

        let elapsed = measureElapsedTime {
            let total = pairs.reduce(0.0) { partialResult, pair in
                partialResult + OCRAccuracyScorer.characterAccuracy(
                    expected: pair.expected,
                    recognized: pair.recognized
                )
            }
            averageAccuracy = total / Double(pairs.count)
        }

        XCTAssertGreaterThanOrEqual(averageAccuracy, 0.98)
        XCTAssertLessThan(elapsed, 1.00)
    }

    /// 生成混合分类的内存文档，用于复用真实搜索匹配逻辑。
    private func makeDocuments(count: Int, referenceDate: Date) -> [ScanDocument] {
        (0..<count).map { index in
            let isInvoice = index.isMultiple(of: 2)
            return ScanDocument(
                title: isInvoice ? "Invoice \(index)" : "Contract \(index)",
                source: .camera,
                categoryId: isInvoice ? "invoice" : "contract",
                createdAt: referenceDate,
                documentDate: referenceDate,
                ocrText: isInvoice ? "invoice total amount \(index)" : "agreement clause \(index)"
            )
        }
    }

    /// 返回代码块耗时，便于在 Windows 静态环境无法运行 XCTest `measure` 时仍保留阈值逻辑。
    private func measureElapsedTime(_ block: () -> Void) -> TimeInterval {
        let startTime = Date()
        block()
        return Date().timeIntervalSince(startTime)
    }
}