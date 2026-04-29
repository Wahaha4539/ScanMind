import XCTest
@testable import ScanMind

/// Epic L 使用的质量样本文档集回归测试。
///
/// 这些测试不依赖真实相机或外部文件，而是用确定性的 OCR 文本样本建立不少于 100 份文档基线，
/// 后续 OCR 准确率、分类准确率、离线和回归测试可以在同一份样本集上继续扩展。
final class QualitySampleDocumentSetTests: XCTestCase {
    func testSampleSetContainsAtLeastOneHundredDocuments() {
        let samples = QualitySampleDocumentSet.samples

        XCTAssertGreaterThanOrEqual(samples.count, 100)
        XCTAssertEqual(Set(samples.map(\.id)).count, samples.count)
    }

    func testSampleSetCoversAllSystemCategoriesAndSources() {
        let samples = QualitySampleDocumentSet.samples
        let coveredCategoryIDs = Set(samples.map(\.expectedCategoryID))
        let coveredSources = Set(samples.map { $0.source.rawValue })

        XCTAssertEqual(coveredCategoryIDs, DocumentCategoryCatalog.supportedCategoryIDs)
        XCTAssertEqual(coveredSources, Set(DocumentSource.allCases.map(\.rawValue)))
    }

    func testSampleSetHasBalancedCategoryCoverageAndLargeDocuments() {
        let samples = QualitySampleDocumentSet.samples
        let samplesByCategory = Dictionary(grouping: samples, by: \.expectedCategoryID)

        for categoryID in DocumentCategoryCatalog.supportedCategoryIDs {
            let categorySamples = samplesByCategory[categoryID] ?? []
            XCTAssertGreaterThanOrEqual(categorySamples.count, 8, "分类样本不足：\(categoryID)")
        }

        XCTAssertTrue(samples.contains { $0.pageCount >= 20 })
        XCTAssertTrue(samples.contains { $0.containsSensitiveText })
    }

    func testSampleDocumentsKeepRequiredMetadataComplete() {
        for sample in QualitySampleDocumentSet.samples {
            XCTAssertFalse(sample.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(sample.ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertTrue((1...20).contains(sample.pageCount))
            XCTAssertTrue((1...5).contains(sample.tags.count))
            XCTAssertTrue(DocumentCategoryCatalog.isSupportedCategoryID(sample.expectedCategoryID))
            XCTAssertFalse(sample.languageHints.isEmpty)
        }
    }
}

/// 一份质量测试样本文档。
///
/// 该结构只保存测试所需的文档元数据和 OCR 真值文本，不写入 SwiftData，也不会创建真实 PDF/图片文件。
struct QualitySampleDocument: Identifiable {
    let id: String
    let title: String
    let expectedCategoryID: String
    let source: DocumentSource
    let pageCount: Int
    let documentDate: Date
    let tags: [String]
    let languageHints: [String]
    let ocrText: String
    let expectedAmount: String?
    let containsSensitiveText: Bool
}

/// 质量测试样本文档集。
///
/// 当前生成 12 个系统分类 × 9 个变体，共 108 份样本文档；生成逻辑固定且无随机数，
/// 便于后续性能、准确率和回归测试复用同一份可重复样本。
enum QualitySampleDocumentSet {
    static let variantsPerCategory = 9
    static let samples: [QualitySampleDocument] = makeSamples()

    private static let baseDate = Date(timeIntervalSince1970: 1_767_225_600)
    private static let pagePattern = [1, 1, 2, 2, 3, 4, 5, 8, 20]
    private static let languagePattern = [
        ["zh-Hans"],
        ["zh-Hans", "en-US"],
        ["en-US", "zh-Hans"]
    ]

    /// 生成完整样本文档列表。
    private static func makeSamples() -> [QualitySampleDocument] {
        var samples: [QualitySampleDocument] = []
        let sources = DocumentSource.allCases

        for (categoryIndex, template) in templates.enumerated() {
            for variant in 0..<variantsPerCategory {
                let sampleNumber = categoryIndex * variantsPerCategory + variant + 1
                let documentDate = baseDate.addingTimeInterval(Double(sampleNumber) * 86_400)
                let pageCount = pagePattern[variant % pagePattern.count]
                let containsSensitiveText = variant == 2 || variant == 7
                let amount = String(format: "%d.00", 80 + sampleNumber * 3)

                samples.append(
                    QualitySampleDocument(
                        id: String(format: "QD-%03d", sampleNumber),
                        title: makeTitle(template: template, sampleNumber: sampleNumber),
                        expectedCategoryID: template.categoryID,
                        source: sources[sampleNumber % sources.count],
                        pageCount: pageCount,
                        documentDate: documentDate,
                        tags: template.tags,
                        languageHints: languagePattern[sampleNumber % languagePattern.count],
                        ocrText: makeOCRText(
                            template: template,
                            sampleNumber: sampleNumber,
                            pageCount: pageCount,
                            amount: amount,
                            containsSensitiveText: containsSensitiveText
                        ),
                        expectedAmount: amount,
                        containsSensitiveText: containsSensitiveText
                    )
                )
            }
        }

        return samples
    }

    /// 创建稳定标题，避免不同测试运行出现不可比较的样本名称。
    private static func makeTitle(template: QualitySampleTemplate, sampleNumber: Int) -> String {
        "\(template.titlePrefix)_样本_\(String(format: "%03d", sampleNumber))"
    }

    /// 创建 OCR 真值文本。
    ///
    /// 文本保留分类关键词、金额、页数和中英混排行；少量样本故意包含敏感字段，
    /// 用于后续验证脱敏、日志和远程 AI 开关路径。
    private static func makeOCRText(
        template: QualitySampleTemplate,
        sampleNumber: Int,
        pageCount: Int,
        amount: String,
        containsSensitiveText: Bool
    ) -> String {
        let sensitiveLine: String
        if containsSensitiveText {
            sensitiveLine = "联系人 1380000\(String(format: "%04d", sampleNumber)) " +
                "邮箱 sample\(sampleNumber)@example.com IDNO 11010519900101" +
                String(format: "%04d", sampleNumber)
        } else {
            sensitiveLine = "联系人信息已省略，仅保留业务校验字段。"
        }

        return """
        \(template.titlePrefix) 质量样本文档 \(String(format: "%03d", sampleNumber))
        类别关键词：\(template.keywords.joined(separator: " "))
        签发方：\(template.issuer) 金额：￥\(amount) 页数：\(pageCount)
        \(template.englishLine)
        \(sensitiveLine)
        """
    }

    private static let templates: [QualitySampleTemplate] = [
        QualitySampleTemplate(
            categoryID: "receipt",
            titlePrefix: "收据小票",
            keywords: ["收据", "小票", "商户", "合计", "实付", "微信支付"],
            tags: ["收据", "报销", "消费"],
            issuer: "便利店示例门店",
            englishLine: "Receipt total and payment method are visible."
        ),
        QualitySampleTemplate(
            categoryID: "invoice",
            titlePrefix: "增值税发票",
            keywords: ["增值税", "发票", "发票号码", "税号", "价税合计", "开票"],
            tags: ["发票", "税务", "报销"],
            issuer: "示例科技有限公司",
            englishLine: "Invoice number and tax amount are included."
        ),
        QualitySampleTemplate(
            categoryID: "contract",
            titlePrefix: "合同协议",
            keywords: ["合同", "协议", "甲方", "乙方", "本合同", "条款", "签署"],
            tags: ["合同", "协议", "签署"],
            issuer: "合同相对方示例公司",
            englishLine: "Agreement clauses and signatures are included."
        ),
        QualitySampleTemplate(
            categoryID: "certificate",
            titlePrefix: "证件证书",
            keywords: ["证书", "证明", "编号", "有效期", "身份证", "护照", "营业执照"],
            tags: ["证件", "证书", "有效期"],
            issuer: "示例认证机构",
            englishLine: "Certificate ID and valid period are included."
        ),
        QualitySampleTemplate(
            categoryID: "insurance",
            titlePrefix: "保险保单",
            keywords: ["保单", "保险", "保险金额", "被保险人", "受益人", "保障"],
            tags: ["保险", "保单", "保障"],
            issuer: "示例保险公司",
            englishLine: "Policy holder and coverage amount are included."
        ),
        QualitySampleTemplate(
            categoryID: "tax",
            titlePrefix: "税务财务",
            keywords: ["税务", "申报", "扣缴", "纳税", "税款", "完税", "财务"],
            tags: ["税务", "财务", "申报"],
            issuer: "示例税务局",
            englishLine: "Tax declaration and payment status are included."
        ),
        QualitySampleTemplate(
            categoryID: "bank",
            titlePrefix: "银行账单",
            keywords: ["银行", "账户", "流水", "交易", "余额", "对账单", "银行卡"],
            tags: ["银行", "账单", "流水"],
            issuer: "示例银行",
            englishLine: "Bank statement balance and transaction rows are included."
        ),
        QualitySampleTemplate(
            categoryID: "medical",
            titlePrefix: "医疗资料",
            keywords: ["医院", "检查报告", "处方", "门诊", "病历", "检验", "诊断"],
            tags: ["医疗", "医院", "报告"],
            issuer: "示例医院",
            englishLine: "Medical report and prescription fields are included."
        ),
        QualitySampleTemplate(
            categoryID: "education",
            titlePrefix: "学习证书",
            keywords: ["学校", "课程", "成绩", "培训", "录取", "学籍", "毕业"],
            tags: ["学习", "课程", "成绩"],
            issuer: "示例学校",
            englishLine: "Course score and enrollment status are included."
        ),
        QualitySampleTemplate(
            categoryID: "travel",
            titlePrefix: "旅行票据",
            keywords: ["机票", "酒店", "航班", "行程", "签证", "登机牌", "车票"],
            tags: ["旅行", "票据", "行程"],
            issuer: "示例旅行平台",
            englishLine: "Travel itinerary and boarding pass fields are included."
        ),
        QualitySampleTemplate(
            categoryID: "home",
            titlePrefix: "房屋家庭",
            keywords: ["租赁", "物业", "水电", "维修", "房租", "房屋", "家庭"],
            tags: ["家庭", "房屋", "维修"],
            issuer: "示例物业服务中心",
            englishLine: "Home rent and utility maintenance fields are included."
        ),
        QualitySampleTemplate(
            categoryID: "other",
            titlePrefix: "其他资料",
            keywords: ["备忘", "资料", "清单", "记录", "待整理", "附件"],
            tags: ["待整理", "资料", "其他"],
            issuer: "个人整理",
            englishLine: "General note without a strong business category."
        )
    ]
}

/// 样本文档模板。
private struct QualitySampleTemplate {
    let categoryID: String
    let titlePrefix: String
    let keywords: [String]
    let tags: [String]
    let issuer: String
    let englishLine: String
}