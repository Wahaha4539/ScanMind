import Foundation

/// 从 OCR 文本中提取日期、金额和机构名称等结构化字段。
///
/// 该工具只做轻量正则和启发式匹配，不输出法律、财税或医疗判断，避免超出文档归档场景。
enum DocumentFieldExtractor {
    /// 从文本中提取第一组可信日期。
    ///
    /// - Parameter text: OCR 文本或标题。
    /// - Returns: 可解析日期；未命中或日期非法时返回 `nil`。
    static func extractDate(from text: String) -> Date? {
        let patterns: [(pattern: String, year: Int, month: Int, day: Int)] = [
            (#"(20\d{2}|19\d{2})\s*[年/\-.]\s*(\d{1,2})\s*[月/\-.]\s*(\d{1,2})\s*日?"#, 1, 2, 3),
            (#"(20\d{2}|19\d{2})(\d{2})(\d{2})"#, 1, 2, 3),
            (#"(\d{1,2})\s*[月/\-.]\s*(\d{1,2})\s*[日/\-.]\s*(20\d{2}|19\d{2})"#, 3, 1, 2)
        ]

        for pattern in patterns {
            guard
                let match = firstMatch(pattern: pattern.pattern, in: text),
                let year = integerGroup(pattern.year, in: text, match: match),
                let month = integerGroup(pattern.month, in: text, match: match),
                let day = integerGroup(pattern.day, in: text, match: match),
                let date = makeDate(year: year, month: month, day: day)
            else { continue }

            return date
        }

        return nil
    }

    /// 从票据类文本中提取金额。
    ///
    /// - Parameter text: OCR 文本或标题。
    /// - Returns: 统一为两位小数的金额字符串；未命中时返回 `nil`。
    static func extractAmount(from text: String) -> String? {
        let patterns = [
            #"(?:价税合计|合计|总计|金额|付款|实付|应付|小计|total|amount)\D{0,16}([¥￥]?\s*\d+(?:,\d{3})*(?:\.\d{1,2})?)"#,
            #"[¥￥]\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)"#
        ]

        let candidates = patterns.flatMap { numericGroups(pattern: $0, in: text) }
        guard let maxAmount = candidates.compactMap(Double.init).max() else { return nil }
        return String(format: "%.2f", maxAmount)
    }

    /// 从常见抬头字段或机构后缀中提取机构名称。
    ///
    /// - Parameter text: OCR 文本或标题。
    /// - Returns: 适合出现在标题中的短机构名称；未命中时返回 `nil`。
    static func extractIssuer(from text: String) -> String? {
        let markers = ["销售方名称", "购买方名称", "商户名称", "收款方", "开票方", "甲方", "乙方", "医院", "学校"]
        let lines = text.components(separatedBy: .newlines)

        for line in lines {
            guard markers.contains(where: { line.localizedCaseInsensitiveContains($0) }) else { continue }
            if let issuer = normalizedIssuer(from: line) {
                return issuer
            }
        }

        let pattern = #"([\u4E00-\u9FA5A-Za-z0-9（）()·]{2,32}(?:公司|医院|银行|学校|酒店|税务局|物业|保险))"#
        guard
            let match = firstMatch(pattern: pattern, in: text),
            let issuer = stringGroup(1, in: text, match: match)
        else { return nil }

        return normalizedIssuer(from: issuer)
    }

    /// 返回第一个正则匹配结果。
    private static func firstMatch(pattern: String, in text: String) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range)
    }

    /// 返回所有第一个捕获组中的金额数字。
    private static func numericGroups(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, options: [], range: range).compactMap { match in
            stringGroup(1, in: text, match: match)?
                .replacingOccurrences(of: "¥", with: "")
                .replacingOccurrences(of: "￥", with: "")
                .replacingOccurrences(of: ",", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// 将捕获组转换为整数。
    private static func integerGroup(_ group: Int, in text: String, match: NSTextCheckingResult) -> Int? {
        guard let value = stringGroup(group, in: text, match: match) else { return nil }
        return Int(value)
    }

    /// 读取指定捕获组的字符串。
    private static func stringGroup(_ group: Int, in text: String, match: NSTextCheckingResult) -> String? {
        guard group < match.numberOfRanges else { return nil }
        let range = match.range(at: group)
        guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
        return String(text[swiftRange])
    }

    /// 创建并校验日期，避免 2026-99-99 等 OCR 噪声被误用。
    private static func makeDate(year: Int, month: Int, day: Int) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.year = year
        components.month = month
        components.day = day
        return components.date
    }

    /// 清理机构名称中的字段标签、冒号和文件名非法字符。
    private static func normalizedIssuer(from rawText: String) -> String? {
        let separators = CharacterSet(charactersIn: ":：")
        let segment = rawText.components(separatedBy: separators).last ?? rawText
        let forbiddenCharacters = CharacterSet(charactersIn: #"\/:*?"<>|"#)
        let issuer = segment
            .components(separatedBy: forbiddenCharacters)
            .joined(separator: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !issuer.isEmpty else { return nil }
        return String(issuer.prefix(18))
    }
}

/// 根据分类、日期和机构生成默认文档标题。
enum DocumentTitleGenerator {
    /// 生成形如 `发票_2026-04-28_示例公司` 的标题。
    ///
    /// - Parameters:
    ///   - categoryID: 系统分类 ID。
    ///   - documentDate: 文档自身日期，优先使用 OCR 提取结果。
    ///   - issuer: 机构或商户名称。
    ///   - fallbackDate: 文档创建时间，用于没有 OCR 日期时兜底。
    /// - Returns: 适合文档库展示和文件分享的标题。
    static func makeTitle(categoryID: String, documentDate: Date?, issuer: String?, fallbackDate: Date?) -> String {
        let categoryName = sanitizedTitlePart(DocumentCategoryCatalog.name(for: categoryID))
        let date = documentDate ?? fallbackDate ?? Date()
        var parts = [categoryName, formattedDate(date)]

        if let issuer = issuer, !issuer.isEmpty {
            parts.append(sanitizedTitlePart(issuer))
        }

        return parts.filter { !$0.isEmpty }.joined(separator: "_")
    }

    /// 统一日期格式，保证自动标题可排序且便于搜索。
    private static func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// 移除标题片段中的路径和文件名非法字符。
    private static func sanitizedTitlePart(_ rawPart: String) -> String {
        let forbiddenCharacters = CharacterSet(charactersIn: #"\/:*?"<>|"#)
        return rawPart
            .components(separatedBy: forbiddenCharacters)
            .joined(separator: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}