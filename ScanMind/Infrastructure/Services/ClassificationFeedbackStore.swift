import Foundation
import OSLog

/// 用户纠正自动分类时产生的反馈记录。
///
/// 记录仅保存分类 ID、置信度和文档 ID，不保存 OCR 全文，便于后续统计规则准确率和改进关键词表。
struct ClassificationFeedbackRecord: Codable, Equatable, Identifiable {
    let id: UUID
    let documentID: UUID
    let suggestedCategoryID: String
    let correctedCategoryID: String
    let suggestedConfidence: Double
    let correctedTitle: String?
    let source: String
    let createdAt: Date

    init(
        id: UUID = UUID(),
        documentID: UUID,
        suggestedCategoryID: String,
        correctedCategoryID: String,
        suggestedConfidence: Double,
        correctedTitle: String? = nil,
        source: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.documentID = documentID
        self.suggestedCategoryID = suggestedCategoryID
        self.correctedCategoryID = correctedCategoryID
        self.suggestedConfidence = suggestedConfidence
        self.correctedTitle = correctedTitle
        self.source = source
        self.createdAt = createdAt
    }
}

/// 基于 UserDefaults 的轻量反馈存储。
///
/// MVP 阶段只需要本地保存纠正记录；后续若接入远程埋点，可从这里统一替换实现。
struct UserDefaultsClassificationFeedbackStore {
    private let key: String
    private let maxRecordCount: Int
    private let userDefaults: UserDefaults

    init(
        key: String = "classificationFeedbackRecords",
        maxRecordCount: Int = 200,
        userDefaults: UserDefaults = .standard
    ) {
        self.key = key
        self.maxRecordCount = maxRecordCount
        self.userDefaults = userDefaults
    }

    /// 读取本地反馈记录。
    func fetchRecords() -> [ClassificationFeedbackRecord] {
        guard
            let data = userDefaults.data(forKey: key),
            let records = try? JSONDecoder().decode([ClassificationFeedbackRecord].self, from: data)
        else { return [] }

        return records
    }

    /// 追加一条反馈记录并限制本地数量。
    ///
    /// - Parameter record: 用户纠正分类时产生的记录。
    /// - Throws: JSON 编码失败时抛出错误。
    func append(_ record: ClassificationFeedbackRecord) throws {
        var records = fetchRecords()
        records.append(record)
        records = Array(records.suffix(maxRecordCount))
        let data = try JSONEncoder().encode(records)
        userDefaults.set(data, forKey: key)
    }
}

/// 分类反馈埋点入口。
enum ClassificationFeedbackAnalytics {
    /// 保存用户纠正记录并写入隐私安全日志。
    ///
    /// - Parameters:
    ///   - documentID: 被纠正文档 ID。
    ///   - suggestedResult: 自动分类建议。
    ///   - correctedCategoryID: 用户最终选择的分类 ID。
    ///   - correctedTitle: 用户确认后的标题。
    ///   - source: 触发位置，例如详情页手动编辑或建议确认页。
    static func recordCorrection(
        documentID: UUID,
        suggestedResult: DocumentClassificationResult,
        correctedCategoryID: String,
        correctedTitle: String?,
        source: String,
        store: UserDefaultsClassificationFeedbackStore = UserDefaultsClassificationFeedbackStore()
    ) {
        let trimmedCorrectedTitle = correctedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSuggestedTitle = suggestedResult.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard suggestedResult.categoryID != correctedCategoryID || trimmedCorrectedTitle != trimmedSuggestedTitle else { return }

        let record = ClassificationFeedbackRecord(
            documentID: documentID,
            suggestedCategoryID: suggestedResult.categoryID,
            correctedCategoryID: correctedCategoryID,
            suggestedConfidence: suggestedResult.confidence,
            correctedTitle: correctedTitle,
            source: source
        )

        do {
            try store.append(record)
            AppLogger.classification.info(
                "分类纠正已记录，suggested: \(suggestedResult.categoryID, privacy: .public), corrected: \(correctedCategoryID, privacy: .public)"
            )
        } catch {
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            AppLogger.classification.error("分类纠正记录保存失败：\(safeDetail, privacy: .public)")
        }
    }
}