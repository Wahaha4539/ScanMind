import Foundation

/// 基于关键词的本地规则分类器。
///
/// 分类器只在设备本地运行，输入 OCR 文本和标题，输出分类、标题、标签、日期、金额和置信度建议。
struct KeywordRuleClassifier: Sendable {
    private let fallbackThreshold: Double

    init(fallbackThreshold: Double = 0.60) {
        self.fallbackThreshold = fallbackThreshold
    }

    /// 对文档标题与 OCR 文本进行规则分类。
    ///
    /// - Parameter input: 待分类文本与元数据。
    /// - Returns: 可供自动应用或用户确认的分类结果。
    func classify(_ input: DocumentClassificationInput) -> DocumentClassificationResult {
        let text = [input.title, input.ocrText]
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let scores = DocumentCategoryCatalog.systemCategories
            .filter { $0.id != DocumentCategoryCatalog.fallbackCategoryID }
            .map { score(category: $0, text: text) }
            .sorted { $0.score > $1.score }

        guard let bestScore = scores.first, bestScore.score > 0 else {
            return fallbackResult(input: input, confidence: 0.20, reason: "未命中系统分类关键词")
        }

        let secondScore = scores.dropFirst().first?.score ?? 0
        let confidence = confidenceValue(bestScore: bestScore.score, secondScore: secondScore)
        guard confidence >= fallbackThreshold else {
            return fallbackResult(input: input, confidence: confidence, reason: "命中关键词较少，置信度低于 0.60")
        }

        return makeResult(
            categoryID: bestScore.category.id,
            input: input,
            confidence: confidence,
            matchedKeywords: bestScore.matchedKeywords,
            isRemote: false
        )
    }

    /// 计算单个分类的关键词得分。
    private func score(category: SystemDocumentCategory, text: String) -> ClassificationScore {
        var matchedKeywords: [String] = []
        var seenKeywords: Set<String> = []
        var score = 0.0

        for keyword in category.strongKeywords where contains(keyword: keyword, in: text) {
            let key = keyword.lowercased()
            guard !seenKeywords.contains(key) else { continue }
            seenKeywords.insert(key)
            matchedKeywords.append(keyword)
            score += 2.0
        }

        for keyword in category.keywords where contains(keyword: keyword, in: text) {
            let key = keyword.lowercased()
            guard !seenKeywords.contains(key) else { continue }
            seenKeywords.insert(key)
            matchedKeywords.append(keyword)
            score += 1.0
        }

        return ClassificationScore(category: category, score: score, matchedKeywords: matchedKeywords)
    }

    /// 执行大小写不敏感的关键词包含判断。
    private func contains(keyword: String, in text: String) -> Bool {
        text.localizedCaseInsensitiveContains(keyword)
    }

    /// 将关键词分数转换为 0...1 置信度。
    private func confidenceValue(bestScore: Double, secondScore: Double) -> Double {
        let margin = max(0, bestScore - secondScore)
        return min(0.98, 0.42 + bestScore * 0.08 + margin * 0.03)
    }

    /// 构建命中分类的完整输出。
    private func makeResult(
        categoryID: String,
        input: DocumentClassificationInput,
        confidence: Double,
        matchedKeywords: [String],
        isRemote: Bool
    ) -> DocumentClassificationResult {
        let text = [input.title, input.ocrText].joined(separator: "\n")
        let documentDate = DocumentFieldExtractor.extractDate(from: text) ?? input.createdAt
        let amount = DocumentFieldExtractor.extractAmount(from: text)
        let issuer = DocumentFieldExtractor.extractIssuer(from: text)
        let title = DocumentTitleGenerator.makeTitle(
            categoryID: categoryID,
            documentDate: documentDate,
            issuer: issuer,
            fallbackDate: input.createdAt
        )
        let reason = "命中关键词：\(matchedKeywords.prefix(5).joined(separator: "、"))"

        return DocumentClassificationResult(
            categoryID: categoryID,
            title: title,
            tags: recommendedTags(categoryID: categoryID, amount: amount, confidence: confidence),
            documentDate: documentDate,
            amount: amount,
            issuer: issuer,
            confidence: confidence,
            reason: reason,
            isRemote: isRemote
        )
    }

    /// 构建低置信度兜底结果。
    private func fallbackResult(
        input: DocumentClassificationInput,
        confidence: Double,
        reason: String
    ) -> DocumentClassificationResult {
        let text = [input.title, input.ocrText].joined(separator: "\n")
        let documentDate = DocumentFieldExtractor.extractDate(from: text) ?? input.createdAt
        let issuer = DocumentFieldExtractor.extractIssuer(from: text)
        let categoryID = DocumentCategoryCatalog.fallbackCategoryID
        let title = DocumentTitleGenerator.makeTitle(
            categoryID: categoryID,
            documentDate: documentDate,
            issuer: issuer,
            fallbackDate: input.createdAt
        )

        return DocumentClassificationResult(
            categoryID: categoryID,
            title: title,
            tags: recommendedTags(categoryID: categoryID, amount: nil, confidence: confidence),
            documentDate: documentDate,
            amount: nil,
            issuer: issuer,
            confidence: min(confidence, fallbackThreshold - 0.01),
            reason: reason,
            isRemote: false
        )
    }

    /// 根据分类和辅助字段生成 1~5 个标签。
    private func recommendedTags(categoryID: String, amount: String?, confidence: Double) -> [String] {
        let category = DocumentCategoryCatalog.category(for: categoryID)
        var tags = category.defaultTags

        if amount != nil, ["receipt", "invoice", "tax"].contains(categoryID) {
            tags.append("金额")
        }

        if confidence < 0.85 {
            // 中等置信度需要用户确认，标签中显式保留提醒，避免用户误以为分类已完全确定。
            tags.append("待确认")
        }

        return Array(tags.prefix(5))
    }
}

/// 单个分类的规则得分。
private struct ClassificationScore {
    let category: SystemDocumentCategory
    let score: Double
    let matchedKeywords: [String]
}