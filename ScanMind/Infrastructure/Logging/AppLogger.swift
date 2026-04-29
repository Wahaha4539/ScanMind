import Foundation
import OSLog

/// 应用统一日志入口。
///
/// 基于 `os.Logger` 按模块划分日志分类，便于后续在 Console 中过滤扫描、OCR、持久化等日志。
/// 注意不要记录 OCR 全文、文件内容等敏感信息；需要输出外部错误描述时先经过 `AppLogSanitizer`。
enum AppLogger {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "ScanMind"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let scan = Logger(subsystem: subsystem, category: "scan")
    static let ocr = Logger(subsystem: subsystem, category: "ocr")
    static let classification = Logger(subsystem: subsystem, category: "classification")
    static let persistence = Logger(subsystem: subsystem, category: "persistence")
    static let sync = Logger(subsystem: subsystem, category: "sync")
    static let subscription = Logger(subsystem: subsystem, category: "subscription")
}

/// 日志敏感信息过滤器。
///
/// 用于把系统错误描述中的邮箱、手机号、身份证号和过长内容脱敏后再写入 `os.Logger`，
/// 避免把用户 OCR 文本、文件名或账号信息泄露到诊断日志。
enum AppLogSanitizer {
    private static let replacement = "[redacted]"

    /// 返回适合写入日志或错误提示的短文本。
    ///
    /// - Parameters:
    ///   - text: 待过滤文本，可能来自系统错误或远程服务返回。
    ///   - maxLength: 最大保留长度，防止整段 OCR 文本被误作为错误描述输出。
    /// - Returns: 已脱敏并截断的文本。
    static func redacted(_ text: String, maxLength: Int = 240) -> String {
        var sanitized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitized = replacingMatches(in: sanitized, pattern: #"[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)
        sanitized = replacingMatches(in: sanitized, pattern: #"(?<!\d)1[3-9]\d{9}(?!\d)"#)
        sanitized = replacingMatches(in: sanitized, pattern: #"(?<![0-9A-Za-z])\d{17}[0-9Xx](?![0-9A-Za-z])"#)

        // 错误描述不应承载全文内容；截断保留排障所需的前缀信息即可。
        if sanitized.count > maxLength {
            sanitized = "\(sanitized.prefix(maxLength))…"
        }

        return sanitized.isEmpty ? "未知错误" : sanitized
    }

    /// 使用正则替换敏感片段；正则构造失败时保守返回原文，避免日志调用引发业务异常。
    private static func replacingMatches(in text: String, pattern: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }
}