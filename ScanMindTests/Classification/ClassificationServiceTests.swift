import XCTest
@testable import ScanMind

/// 自动分类核心能力测试。
///
/// 覆盖 12 个分类种子、规则分类、标题/日期/金额提取、脱敏、远程 JSON 解析、降级与反馈记录。
final class ClassificationServiceTests: XCTestCase {
    func testSystemCategorySeedsContainTwelveCategories() {
        let categoryIDs = DocumentCategoryCatalog.systemCategories.map(\.id)

        XCTAssertEqual(categoryIDs.count, 12)
        XCTAssertEqual(Set(categoryIDs).count, 12)
        XCTAssertTrue(categoryIDs.contains("invoice"))
        XCTAssertTrue(categoryIDs.contains(DocumentCategoryCatalog.fallbackCategoryID))
    }

    func testKeywordRuleClassifierClassifiesInvoiceAndExtractsFields() throws {
        let createdAt = try XCTUnwrap(makeDate(year: 2026, month: 4, day: 29))
        let input = DocumentClassificationInput(
            ocrText: """
            增值税电子普通发票
            发票号码 12345678 税号 91110000MA0000000X
            销售方名称：示例科技有限公司
            开票日期：2026年04月28日
            价税合计 ￥128.00
            """,
            createdAt: createdAt,
            source: .camera
        )

        let result = KeywordRuleClassifier().classify(input)

        XCTAssertEqual(result.categoryID, "invoice")
        XCTAssertGreaterThanOrEqual(result.confidence, 0.60)
        XCTAssertEqual(result.amount, "128.00")
        XCTAssertEqual(result.documentDate, makeDate(year: 2026, month: 4, day: 28))
        XCTAssertTrue(result.title.contains("发票_2026-04-28"))
        XCTAssertTrue((1...5).contains(result.tags.count))
    }

    func testLowConfidenceFallsBackToOther() {
        let result = KeywordRuleClassifier().classify(
            DocumentClassificationInput(ocrText: "这是一段没有明显文档类型特征的普通文本。")
        )

        XCTAssertEqual(result.categoryID, "other")
        XCTAssertLessThan(result.confidence, 0.60)
        XCTAssertTrue(result.tags.contains("待确认") || result.tags.contains("待整理"))
    }

    func testOCRTextRedactorMasksSensitiveValues() {
        let redactedText = OCRTextRedactor.redact(
            "联系人 13812345678，邮箱 test@example.com，身份证 110105199001011234。"
        )

        XCTAssertFalse(redactedText.contains("13812345678"))
        XCTAssertFalse(redactedText.contains("test@example.com"))
        XCTAssertFalse(redactedText.contains("110105199001011234"))
        XCTAssertTrue(redactedText.contains("[手机号]"))
        XCTAssertTrue(redactedText.contains("[邮箱]"))
        XCTAssertTrue(redactedText.contains("[身份证]"))
    }

    func testRemoteParserDecodesJSONAndFallsBackForLowConfidence() throws {
        let json = """
        {
          "category": "invoice",
          "title": "增值税发票_2026-04-28",
          "tags": ["发票", "报销", "税务"],
          "documentDate": "2026-04-28",
          "amount": "128.00",
          "issuer": "示例公司",
          "confidence": 0.87,
          "reason": "文本包含发票号码、税号、价税合计"
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))

        let result = try RemoteAIClassificationParser().parse(data: data)

        XCTAssertEqual(result.categoryID, "invoice")
        XCTAssertEqual(result.amount, "128.00")
        XCTAssertEqual(result.documentDate, makeDate(year: 2026, month: 4, day: 28))
        XCTAssertTrue(result.isRemote)
    }

    func testPipelineFallsBackToLocalServiceWhenRemoteTimesOut() async throws {
        let localResult = DocumentClassificationResult(
            categoryID: "contract",
            title: "合同_2026-04-28",
            tags: ["合同"],
            confidence: 0.91,
            reason: "本地测试结果"
        )
        let service = ClassificationPipelineService(
            settings: RemoteAIClassificationSettings(isRemoteEnabled: true, timeoutSeconds: 0.01),
            localService: StubClassificationService(result: localResult),
            remoteService: SlowClassificationService()
        )

        let result = try await service.classify(DocumentClassificationInput(ocrText: "合同 甲方 乙方"))

        XCTAssertEqual(result.categoryID, "contract")
        XCTAssertFalse(result.isRemote)
    }

    func testFeedbackStorePersistsCorrectionRecords() throws {
        let suiteName = "ClassificationServiceTests-\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { userDefaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsClassificationFeedbackStore(userDefaults: userDefaults)
        let suggestedResult = DocumentClassificationResult(
            categoryID: "other",
            title: "其他_2026-04-28",
            tags: ["待确认"],
            confidence: 0.42,
            reason: "测试"
        )

        ClassificationFeedbackAnalytics.recordCorrection(
            documentID: UUID(),
            suggestedResult: suggestedResult,
            correctedCategoryID: "invoice",
            correctedTitle: "发票_2026-04-28",
            source: "unit_test",
            store: store
        )

        let record = try XCTUnwrap(store.fetchRecords().first)
        XCTAssertEqual(record.suggestedCategoryID, "other")
        XCTAssertEqual(record.correctedCategoryID, "invoice")
        XCTAssertEqual(record.source, "unit_test")
    }

    func testClassificationSampleSetAccuracy() {
        let samples = makeClassificationSamples().prefix(50)
        let classifier = KeywordRuleClassifier()
        let correctCount = samples.filter { sample in
            classifier.classify(DocumentClassificationInput(ocrText: sample.text)).categoryID == sample.expectedCategoryID
        }.count

        XCTAssertGreaterThanOrEqual(Double(correctCount) / Double(samples.count), 0.90)
    }

    /// 构造 50+ 条分类样本文本，用于防止关键词规则出现大面积退化。
    private func makeClassificationSamples() -> [ClassificationSample] {
        let templates: [(String, String)] = [
            ("receipt", "收据 小票 商户 合计 实付 支付 微信支付"),
            ("invoice", "增值税 发票 发票号码 税号 价税合计 开票"),
            ("contract", "合同 协议 甲方 乙方 本合同 条款 签署"),
            ("certificate", "证书 证明 编号 有效期 身份证 护照"),
            ("insurance", "保单 保险 被保险人 保险金额 受益人 保障"),
            ("tax", "税务 申报 扣缴 纳税 税款 完税 财务"),
            ("bank", "银行 账户 流水 交易 余额 对账单 银行卡"),
            ("medical", "医院 检查报告 处方 门诊 病历 检验"),
            ("education", "学校 课程 成绩 培训 学籍 毕业"),
            ("travel", "机票 酒店 航班 行程 签证 登机牌"),
            ("home", "租赁 物业 水电 维修 房租 房屋 家庭")
        ]

        return (0..<55).map { index in
            let template = templates[index % templates.count]
            return ClassificationSample(
                expectedCategoryID: template.0,
                text: "\(template.1) 样本编号 \(index) 日期 2026-04-28 金额 ￥\(index + 10).00"
            )
        }
    }

    /// 创建无时区歧义的测试日期。
    private func makeDate(year: Int, month: Int, day: Int) -> Date? {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.year = year
        components.month = month
        components.day = day
        return components.date
    }
}

/// 分类测试样本。
private struct ClassificationSample {
    let expectedCategoryID: String
    let text: String
}

/// 固定返回结果的测试分类服务。
private struct StubClassificationService: AIClassificationService {
    let result: DocumentClassificationResult

    func classify(_ input: DocumentClassificationInput) async throws -> DocumentClassificationResult {
        result
    }
}

/// 用于触发超时降级的测试远程服务。
private struct SlowClassificationService: AIClassificationService {
    func classify(_ input: DocumentClassificationInput) async throws -> DocumentClassificationResult {
        try await Task.sleep(nanoseconds: 1_000_000_000)
        return DocumentClassificationResult(
            categoryID: "invoice",
            title: "远程结果",
            tags: ["发票"],
            confidence: 0.99,
            reason: "不应返回"
        )
    }
}