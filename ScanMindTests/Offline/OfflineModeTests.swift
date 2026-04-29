import XCTest
@testable import ScanMind

/// 离线模式测试。
///
/// 验证网络不可用时，ScanMind 的核心本地能力仍可运行：远程分类失败会回退本地规则，
/// 已有文档仍可搜索，质量样本文档仍可被本地规则分类。
final class OfflineModeTests: XCTestCase {
    func testRemoteClassificationFallsBackToLocalWhenNetworkUnavailable() async throws {
        let localResult = DocumentClassificationResult(
            categoryID: "invoice",
            title: "发票_离线回退",
            tags: ["发票", "离线"],
            confidence: 0.92,
            reason: "离线测试本地结果"
        )
        let service = ClassificationPipelineService(
            settings: RemoteAIClassificationSettings(isRemoteEnabled: true, timeoutSeconds: 0.20),
            localService: FixedOfflineClassificationService(result: localResult),
            remoteService: NetworkUnavailableClassificationService()
        )

        let result = try await service.classify(DocumentClassificationInput(ocrText: "增值税 发票 价税合计"))

        XCTAssertEqual(result.categoryID, "invoice")
        XCTAssertFalse(result.isRemote)
        XCTAssertEqual(result.reason, "离线测试本地结果")
    }

    func testLocalSearchStillWorksWithoutNetwork() {
        let referenceDate = Date()
        let documents = makeOfflineDocuments(referenceDate: referenceDate)
        let criteria = DocumentSearchCriteria(
            query: "offline invoice",
            categoryID: "invoice",
            tagID: nil,
            dateFilter: .all,
            customStartDate: referenceDate,
            customEndDate: referenceDate
        )

        let results = documents.filter {
            DocumentSearchMatcher.matches($0, criteria: criteria, referenceDate: referenceDate)
        }

        XCTAssertEqual(results.map(\.title), ["Offline Invoice"])
    }

    func testQualitySamplesCanBeClassifiedLocallyOffline() {
        let classifier = KeywordRuleClassifier()
        let samples = Array(QualitySampleDocumentSet.samples.prefix(24))

        let correctCount = samples.filter { sample in
            classifier.classify(
                DocumentClassificationInput(
                    title: sample.title,
                    ocrText: sample.ocrText,
                    createdAt: sample.documentDate,
                    source: sample.source
                )
            ).categoryID == sample.expectedCategoryID
        }.count

        XCTAssertEqual(correctCount, samples.count)
    }

    /// 构造离线搜索测试用内存文档。
    private func makeOfflineDocuments(referenceDate: Date) -> [ScanDocument] {
        [
            ScanDocument(
                title: "Offline Invoice",
                source: .camera,
                categoryId: "invoice",
                createdAt: referenceDate,
                documentDate: referenceDate,
                ocrText: "offline invoice total amount"
            ),
            ScanDocument(
                title: "Offline Contract",
                source: .fileImport,
                categoryId: "contract",
                createdAt: referenceDate,
                documentDate: referenceDate,
                ocrText: "offline agreement clause"
            )
        ]
    }
}

/// 固定返回本地分类结果的离线测试服务。
private struct FixedOfflineClassificationService: AIClassificationService {
    let result: DocumentClassificationResult

    func classify(_ input: DocumentClassificationInput) async throws -> DocumentClassificationResult {
        result
    }
}

/// 模拟网络不可用的远程分类服务。
private struct NetworkUnavailableClassificationService: AIClassificationService {
    func classify(_ input: DocumentClassificationInput) async throws -> DocumentClassificationResult {
        throw URLError(.notConnectedToInternet)
    }
}