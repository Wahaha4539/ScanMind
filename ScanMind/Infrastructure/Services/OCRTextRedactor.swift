import Foundation

/// OCR 文本脱敏工具。
///
/// 远程 AI 分类只能接收脱敏后的文本片段，避免手机号、身份证号和邮箱离开设备。
enum OCRTextRedactor {
    /// 替换手机号、身份证号和邮箱等敏感信息。
    ///
    /// - Parameter text: 原始 OCR 文本。
    /// - Returns: 已用占位符替换敏感信息的文本。
    static func redact(_ text: String) -> String {
        var redactedText = text
        let rules: [(pattern: String, replacement: String)] = [
            (#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, "[邮箱]"),
            (#"(?<!\d)1[3-9]\d{9}(?!\d)"#, "[手机号]"),
            (#"(?<![0-9A-Za-z])\d{6}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[0-9Xx](?![0-9A-Za-z])"#, "[身份证]")
        ]

        for rule in rules {
            redactedText = replace(pattern: rule.pattern, in: redactedText, replacement: rule.replacement)
        }

        return redactedText
    }

    /// 执行单条正则替换；正则创建失败时保留原文，避免脱敏工具崩溃影响本地分类。
    private static func replace(pattern: String, in text: String, replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: replacement)
    }
}