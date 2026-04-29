import XCTest
@testable import ScanMind

/// 分类准确率测试。
///
/// 使用 L-01 建立的 108 份质量样本文档作为统一基线，验证本地关键词分类器在所有系统分类上的
/// 命中率、混淆分布和结果元数据完整性。
final class ClassificationAccuracyTests: XCTestCase {
    func testKeywordClassifierMeetsQualitySampleAccuracyBaseline() {
        let report = ClassificationAccuracyReport.evaluate(samples: QualitySampleDocumentSet.samples)

        XCTAssertEqual(report.sampleCount, QualitySampleDocumentSet.samples.count)
        XCTAssertGreaterThanOrEqual(report.overallAccuracy, 0.95)
        XCTAssertTrue(report.misclassifiedSamples.isEmpty, report.failureSummary)
    }

    func testKeywordClassifierCoversEveryCategoryWithMinimumPerCategoryAccuracy() {
        let report = ClassificationAccuracyReport.evaluate(samples: QualitySampleDocumentSet.samples)

        for categoryID in DocumentCategoryCatalog.supportedCategoryIDs {
            let accuracy = report.categoryAccuracy[categoryID] ?? 0
            XCTAssertGreaterThanOrEqual(accuracy, 0.90, "分类 \(categoryID) 准确率不足")
        }
    }

    func testClassificationResultsKeepRequiredMetadataComplete() {
        let classifier = KeywordRuleClassifier()

        for sample in QualitySampleDocumentSet.samples {
            let result = classifier.classify(
                DocumentClassificationInput(
                    title: sample.title,
                    ocrText: sample.ocrText,
                    createdAt: sample.documentDate,
                    source: sample.source
                )
            )

            XCTAssertTrue(DocumentCategoryCatalog.isSupportedCategoryID(result.categoryID))
            XCTAssertFalse(result.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertTrue((1...5).contains(result.tags.count))
            XCTAssertFalse(result.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

/// 分类准确率评估报告。
private struct ClassificationAccuracyReport {
    let sampleCount: Int
    let correctCount: Int
    let categoryAccuracy: [String: Double]
    let misclassifiedSamples: [ClassificationMismatch]

    var overallAccuracy: Double {
        guard sampleCount > 0 else { return 0 }
        return Double(correctCount) / Double(sampleCount)
    }

    var failureSummary: String {
        misclassifiedSamples
            .prefix(10)
            .map { "\($0.sampleID): expected=\($0.expectedCategoryID), actual=\($0.actualCategoryID)" }
            .joined(separator: "\n")
    }

    /// 运行分类器并按整体与分类维度汇总准确率。
    static func evaluate(samples: [QualitySampleDocument]) -> ClassificationAccuracyReport {
        let classifier = KeywordRuleClassifier()
        var correctCount = 0
        var misclassifiedSamples: [ClassificationMismatch] = []
        var totalByCategory: [String: Int] = [:]
        var correctByCategory: [String: Int] = [:]

        for sample in samples {
            let result = classifier.classify(
                DocumentClassificationInput(
                    title: sample.title,
                    ocrText: sample.ocrText,
                    createdAt: sample.documentDate,
                    source: sample.source
                )
            )
            totalByCategory[sample.expectedCategoryID, default: 0] += 1

            if result.categoryID == sample.expectedCategoryID {
                correctCount += 1
                correctByCategory[sample.expectedCategoryID, default: 0] += 1
            } else {
                misclassifiedSamples.append(
                    ClassificationMismatch(
                        sampleID: sample.id,
                        expectedCategoryID: sample.expectedCategoryID,
                        actualCategoryID: result.categoryID
                    )
                )
            }
        }

        return ClassificationAccuracyReport(
            sampleCount: samples.count,
            correctCount: correctCount,
            categoryAccuracy: makeCategoryAccuracy(
                totalByCategory: totalByCategory,
                correctByCategory: correctByCategory
            ),
            misclassifiedSamples: misclassifiedSamples
        )
    }

    /// 按分类计算准确率，避免测试里重复展开字典计数逻辑。
    private static func makeCategoryAccuracy(
        totalByCategory: [String: Int],
        correctByCategory: [String: Int]
    ) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: totalByCategory.map { element in
            let categoryID = element.key
            let total = element.value
            guard total > 0 else { return (categoryID, 0) }
            let accuracy = Double(correctByCategory[categoryID, default: 0]) / Double(total)
            return (categoryID, accuracy)
        })
    }
}

/// 单个分类误判记录。
private struct ClassificationMismatch {
    let sampleID: String
    let expectedCategoryID: String
    let actualCategoryID: String
}