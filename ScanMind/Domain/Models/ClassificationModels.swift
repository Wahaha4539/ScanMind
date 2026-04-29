import Foundation

/// 系统文档分类的值类型定义。
///
/// 该类型不依赖 SwiftData，供规则分类、UI 展示和种子数据写入共同复用，避免分类 ID 与名称散落在多处。
struct SystemDocumentCategory: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let iconName: String
    let sortOrder: Int
    let strongKeywords: [String]
    let keywords: [String]
    let defaultTags: [String]
}

/// ScanMind MVP 的系统分类目录。
///
/// 目录固定包含设计文档要求的 12 个分类，并提供 ID 校验与展示名称查询能力。
enum DocumentCategoryCatalog {
    static let fallbackCategoryID = "other"

    /// 12 个系统分类的种子定义。
    ///
    /// 副作用：无。SwiftData 写入由应用启动种子逻辑完成。
    static let systemCategories: [SystemDocumentCategory] = [
        SystemDocumentCategory(
            id: "receipt",
            name: "收据/小票",
            iconName: "receipt",
            sortOrder: 0,
            strongKeywords: ["收据", "小票", "合计", "实付", "支付", "商户", "收款"],
            keywords: ["付款", "消费", "找零", "微信支付", "支付宝", "pos", "total", "receipt"],
            defaultTags: ["收据", "报销", "消费"]
        ),
        SystemDocumentCategory(
            id: "invoice",
            name: "发票",
            iconName: "doc.text",
            sortOrder: 1,
            strongKeywords: ["发票", "发票代码", "发票号码", "税号", "增值税", "价税合计", "开票"],
            keywords: ["购买方", "销售方", "纳税人识别号", "税额", "invoice", "tax invoice"],
            defaultTags: ["发票", "税务", "报销"]
        ),
        SystemDocumentCategory(
            id: "contract",
            name: "合同/协议",
            iconName: "doc.plaintext",
            sortOrder: 2,
            strongKeywords: ["合同", "协议", "甲方", "乙方", "签署", "本合同", "条款"],
            keywords: ["违约", "期限", "盖章", "签字", "agreement", "contract"],
            defaultTags: ["合同", "协议", "签署"]
        ),
        SystemDocumentCategory(
            id: "certificate",
            name: "证件/证书",
            iconName: "checkmark.seal",
            sortOrder: 3,
            strongKeywords: ["证书", "证明", "编号", "有效期", "身份证", "护照", "营业执照"],
            keywords: ["资格", "证件", "出生证明", "户口簿", "certificate", "license"],
            defaultTags: ["证件", "证书", "有效期"]
        ),
        SystemDocumentCategory(
            id: "insurance",
            name: "保险/保单",
            iconName: "shield",
            sortOrder: 4,
            strongKeywords: ["保单", "保险", "保险金额", "被保险人", "受益人", "保障"],
            keywords: ["投保人", "理赔", "保费", "险种", "policy", "insurance"],
            defaultTags: ["保险", "保单", "保障"]
        ),
        SystemDocumentCategory(
            id: "tax",
            name: "税务/财务",
            iconName: "yensign.circle",
            sortOrder: 5,
            strongKeywords: ["税务", "申报", "扣缴", "纳税", "税款", "完税", "财务"],
            keywords: ["个税", "所得税", "税单", "税务局", "tax", "declaration"],
            defaultTags: ["税务", "财务", "申报"]
        ),
        SystemDocumentCategory(
            id: "bank",
            name: "银行/账单",
            iconName: "building.columns",
            sortOrder: 6,
            strongKeywords: ["银行", "账户", "流水", "交易", "余额", "对账单", "银行卡"],
            keywords: ["开户行", "转账", "存款", "支出", "bank", "statement"],
            defaultTags: ["银行", "账单", "流水"]
        ),
        SystemDocumentCategory(
            id: "medical",
            name: "医疗资料",
            iconName: "cross.case",
            sortOrder: 7,
            strongKeywords: ["医院", "检查报告", "处方", "门诊", "病历", "检验", "诊断"],
            keywords: ["医生", "药品", "体检", "影像", "medical", "hospital"],
            defaultTags: ["医疗", "医院", "报告"]
        ),
        SystemDocumentCategory(
            id: "education",
            name: "学习/证书",
            iconName: "graduationcap",
            sortOrder: 8,
            strongKeywords: ["学校", "课程", "成绩", "培训", "录取", "学籍", "毕业"],
            keywords: ["考试", "作业", "教材", "学院", "education", "course"],
            defaultTags: ["学习", "课程", "成绩"]
        ),
        SystemDocumentCategory(
            id: "travel",
            name: "旅行/票据",
            iconName: "airplane",
            sortOrder: 9,
            strongKeywords: ["机票", "酒店", "航班", "行程", "签证", "登机牌", "车票"],
            keywords: ["预订", "机场", "出行", "入住", "travel", "itinerary"],
            defaultTags: ["旅行", "票据", "行程"]
        ),
        SystemDocumentCategory(
            id: "home",
            name: "房屋/家庭",
            iconName: "house",
            sortOrder: 10,
            strongKeywords: ["租赁", "物业", "水电", "维修", "房租", "房屋", "家庭"],
            keywords: ["租房", "宽带", "燃气", "家政", "home", "rent"],
            defaultTags: ["家庭", "房屋", "维修"]
        ),
        SystemDocumentCategory(
            id: "other",
            name: "其他",
            iconName: "folder",
            sortOrder: 11,
            strongKeywords: [],
            keywords: [],
            defaultTags: ["待整理"]
        )
    ]

    /// 全部合法分类 ID。
    static var supportedCategoryIDs: Set<String> {
        Set(systemCategories.map(\.id))
    }

    /// 判断分类 ID 是否属于系统目录。
    static func isSupportedCategoryID(_ categoryID: String) -> Bool {
        supportedCategoryIDs.contains(categoryID)
    }

    /// 按 ID 查询分类定义，未知 ID 会返回其他分类。
    static func category(for categoryID: String) -> SystemDocumentCategory {
        systemCategories.first { $0.id == categoryID }
            ?? systemCategories.first { $0.id == fallbackCategoryID }
            ?? SystemDocumentCategory(
                id: fallbackCategoryID,
                name: "其他",
                iconName: "folder",
                sortOrder: 11,
                strongKeywords: [],
                keywords: [],
                defaultTags: ["待整理"]
            )
    }

    /// 按 ID 返回展示名称。
    static func name(for categoryID: String) -> String {
        category(for: categoryID).name
    }
}

/// 自动分类服务的输入。
///
/// 输入仅包含标题、OCR 文本和少量元数据；远程服务必须在发送 OCR 文本前执行脱敏。
struct DocumentClassificationInput: Equatable, Sendable {
    var title: String
    var ocrText: String
    var createdAt: Date?
    var source: DocumentSource?

    init(
        title: String = "",
        ocrText: String = "",
        createdAt: Date? = nil,
        source: DocumentSource? = nil
    ) {
        self.title = title
        self.ocrText = ocrText
        self.createdAt = createdAt
        self.source = source
    }
}

/// 自动分类服务输出的归档建议。
///
/// 结果包含分类、标题、标签、日期和金额等可被用户确认或修改的字段，不包含 OCR 原文。
struct DocumentClassificationResult: Codable, Equatable, Sendable {
    var categoryID: String
    var title: String
    var tags: [String]
    var documentDate: Date?
    var amount: String?
    var issuer: String?
    var confidence: Double
    var reason: String
    var isRemote: Bool

    init(
        categoryID: String,
        title: String,
        tags: [String],
        documentDate: Date? = nil,
        amount: String? = nil,
        issuer: String? = nil,
        confidence: Double,
        reason: String,
        isRemote: Bool = false
    ) {
        self.categoryID = DocumentCategoryCatalog.isSupportedCategoryID(categoryID)
            ? categoryID
            : DocumentCategoryCatalog.fallbackCategoryID
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tags = Self.normalizedTags(tags)
        self.documentDate = documentDate
        self.amount = amount?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.issuer = issuer?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.confidence = min(max(confidence, 0), 1)
        self.reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isRemote = isRemote
    }

    /// 去重并限制标签数量，保证推荐标签始终符合 1~5 个的 MVP 约束。
    private static func normalizedTags(_ tags: [String]) -> [String] {
        var seen: Set<String> = []
        let normalized = tags.compactMap { rawTag -> String? in
            let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty else { return nil }

            let key = tag.lowercased()
            guard !seen.contains(key) else { return nil }
            seen.insert(key)
            return tag
        }

        return Array((normalized.isEmpty ? ["待整理"] : normalized).prefix(5))
    }
}

/// 用户在分类确认页中可编辑的归档草稿。
///
/// 草稿保留原始建议和用户最终选择，保存后可用于写入文档元数据并记录纠正反馈。
struct DocumentClassificationDraft: Equatable, Sendable {
    var suggestedResult: DocumentClassificationResult
    var title: String
    var categoryID: String
    var tags: [String]
    var isUserModified: Bool

    init(suggestedResult: DocumentClassificationResult, isUserModified: Bool = false) {
        self.suggestedResult = suggestedResult
        self.title = suggestedResult.title
        self.categoryID = suggestedResult.categoryID
        self.tags = suggestedResult.tags
        self.isUserModified = isUserModified
    }

    /// 将草稿转换为最终确认结果。
    var confirmedResult: DocumentClassificationResult {
        DocumentClassificationResult(
            categoryID: categoryID,
            title: title,
            tags: tags,
            documentDate: suggestedResult.documentDate,
            amount: suggestedResult.amount,
            issuer: suggestedResult.issuer,
            confidence: suggestedResult.confidence,
            reason: suggestedResult.reason,
            isRemote: suggestedResult.isRemote
        )
    }

    /// 标签编辑框使用的逗号分隔文本。
    var tagText: String {
        get { tags.joined(separator: "、") }
        set { tags = Self.normalizedTags(from: newValue) }
    }

    /// 更新标题并标记为用户已修改。
    mutating func updateTitle(_ newTitle: String) {
        title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        isUserModified = true
    }

    /// 更新分类并标记为用户已修改。
    mutating func updateCategoryID(_ newCategoryID: String) {
        categoryID = DocumentCategoryCatalog.isSupportedCategoryID(newCategoryID)
            ? newCategoryID
            : DocumentCategoryCatalog.fallbackCategoryID
        isUserModified = true
    }

    /// 更新标签并标记为用户已修改。
    mutating func updateTagText(_ newTagText: String) {
        tagText = newTagText
        isUserModified = true
    }

    /// 从用户输入中提取 1~5 个标签。
    static func normalizedTags(from tagText: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",，、;；\n")
        var seen: Set<String> = []
        let tags = tagText.components(separatedBy: separators).compactMap { rawTag -> String? in
            let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty else { return nil }

            let key = tag.lowercased()
            guard !seen.contains(key) else { return nil }
            seen.insert(key)
            return tag
        }

        return Array((tags.isEmpty ? ["待整理"] : tags).prefix(5))
    }
}