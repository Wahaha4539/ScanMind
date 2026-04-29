import Foundation
import OSLog

/// 自动分类服务协议。
///
/// 本地规则分类、远程 AI 分类和带降级的组合服务都遵循该协议，方便后续替换实现。
protocol AIClassificationService: Sendable {
    /// 对文档进行分类并返回归档建议。
    ///
    /// - Parameter input: 文档标题、OCR 文本和元数据。
    /// - Returns: 分类、标题、标签和结构化字段建议。
    func classify(_ input: DocumentClassificationInput) async throws -> DocumentClassificationResult
}

/// 本地规则分类服务。
struct LocalAIClassificationService: AIClassificationService {
    private let classifier: KeywordRuleClassifier

    init(classifier: KeywordRuleClassifier = KeywordRuleClassifier()) {
        self.classifier = classifier
    }

    func classify(_ input: DocumentClassificationInput) async throws -> DocumentClassificationResult {
        classifier.classify(input)
    }
}

/// 远程 AI 分类开关和超时设置。
struct RemoteAIClassificationSettings: Equatable, Sendable {
    static let isEnabledKey = "remoteAIClassificationEnabled"

    var isRemoteEnabled: Bool
    var timeoutSeconds: TimeInterval
    var endpoint: URL?

    init(isRemoteEnabled: Bool = false, timeoutSeconds: TimeInterval = 6, endpoint: URL? = nil) {
        self.isRemoteEnabled = isRemoteEnabled
        self.timeoutSeconds = timeoutSeconds
        self.endpoint = endpoint
    }

    /// 从 `UserDefaults` 读取运行时设置。
    ///
    /// 远程 AI 默认关闭；当前 MVP 未配置服务端地址，即使用户开启也会自动回退本地规则。
    static func fromUserDefaults(_ userDefaults: UserDefaults = .standard) -> RemoteAIClassificationSettings {
        RemoteAIClassificationSettings(isRemoteEnabled: userDefaults.bool(forKey: isEnabledKey))
    }
}

/// 远程 AI 分类错误。
enum AIClassificationError: LocalizedError, Equatable {
    case remoteNotConfigured
    case invalidRemoteResponse
    case timeout

    var errorDescription: String? {
        switch self {
        case .remoteNotConfigured:
            return "远程 AI 分类服务尚未配置。"
        case .invalidRemoteResponse:
            return "远程 AI 分类返回格式无效。"
        case .timeout:
            return "远程 AI 分类超时。"
        }
    }
}

/// 远程 AI 分类服务。
///
/// 当前实现预留 HTTP JSON 调用能力；未配置 endpoint 时会抛错，并由组合服务回退到本地规则。
struct RemoteAIClassificationService: AIClassificationService {
    private let endpoint: URL?
    private let parser: RemoteAIClassificationParser

    init(endpoint: URL? = nil, parser: RemoteAIClassificationParser = RemoteAIClassificationParser()) {
        self.endpoint = endpoint
        self.parser = parser
    }

    func classify(_ input: DocumentClassificationInput) async throws -> DocumentClassificationResult {
        guard let endpoint else { throw AIClassificationError.remoteNotConfigured }

        let payload = RemoteAIClassificationRequest(
            title: input.title,
            redactedOCRText: String(OCRTextRedactor.redact(input.ocrText).prefix(4_000)),
            createdAt: input.createdAt
        )
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard
            let httpResponse = response as? HTTPURLResponse,
            (200..<300).contains(httpResponse.statusCode)
        else { throw AIClassificationError.invalidRemoteResponse }

        var result = try parser.parse(data: data)
        result.isRemote = true
        return result
    }
}

/// 远程 AI JSON 解析器。
struct RemoteAIClassificationParser: Sendable {
    /// 将远程 JSON 解析成统一的分类结果。
    ///
    /// - Parameter data: 远程 AI 返回的 UTF-8 JSON。
    /// - Returns: 已校验分类 ID 和置信度的分类结果。
    /// - Throws: JSON 结构不符合约定时抛出解析错误。
    func parse(data: Data) throws -> DocumentClassificationResult {
        let response = try JSONDecoder().decode(RemoteAIClassificationResponse.self, from: data)
        let rawCategoryID = response.category.trimmingCharacters(in: .whitespacesAndNewlines)
        let validCategoryID = DocumentCategoryCatalog.isSupportedCategoryID(rawCategoryID)
            ? rawCategoryID
            : DocumentCategoryCatalog.fallbackCategoryID
        let confidence = min(max(response.confidence, 0), 1)
        let categoryID = confidence < 0.60 ? DocumentCategoryCatalog.fallbackCategoryID : validCategoryID
        let documentDate = Self.parseDate(response.documentDate)
        let title = response.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = DocumentTitleGenerator.makeTitle(
            categoryID: categoryID,
            documentDate: documentDate,
            issuer: response.issuer,
            fallbackDate: nil
        )

        return DocumentClassificationResult(
            categoryID: categoryID,
            title: title?.isEmpty == false ? title ?? fallbackTitle : fallbackTitle,
            tags: response.tags ?? DocumentCategoryCatalog.category(for: categoryID).defaultTags,
            documentDate: documentDate,
            amount: response.amount,
            issuer: response.issuer,
            confidence: confidence,
            reason: response.reason ?? "远程 AI 返回分类建议",
            isRemote: true
        )
    }

    /// 解析远程约定的 `yyyy-MM-dd` 日期。
    private static func parseDate(_ rawDate: String?) -> Date? {
        guard let rawDate, !rawDate.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: rawDate)
    }
}

/// 带远程开关、超时和本地降级的分类服务。
struct ClassificationPipelineService: AIClassificationService {
    private let settings: RemoteAIClassificationSettings
    private let localService: any AIClassificationService
    private let remoteService: any AIClassificationService

    init(
        settings: RemoteAIClassificationSettings = .fromUserDefaults(),
        localService: any AIClassificationService = LocalAIClassificationService(),
        remoteService: any AIClassificationService = RemoteAIClassificationService()
    ) {
        self.settings = settings
        self.localService = localService
        self.remoteService = remoteService
    }

    /// 创建应用运行时默认服务。
    static func live() -> ClassificationPipelineService {
        ClassificationPipelineService(settings: .fromUserDefaults())
    }

    func classify(_ input: DocumentClassificationInput) async throws -> DocumentClassificationResult {
        guard settings.isRemoteEnabled else {
            return try await localService.classify(input)
        }

        do {
            return try await withTimeout(seconds: settings.timeoutSeconds) {
                try await remoteService.classify(input)
            }
        } catch {
            // 远程 AI 是增强能力，失败或超时时必须回退本地规则，确保扫描保存流程不被网络阻塞。
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            AppLogger.classification.warning("远程 AI 分类失败，已回退本地规则：\(safeDetail, privacy: .public)")
            return try await localService.classify(input)
        }
    }

    /// 为远程调用增加超时保护。
    private func withTimeout<ResultType: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> ResultType
    ) async throws -> ResultType {
        try await withThrowingTaskGroup(of: ResultType.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                let nanoseconds = UInt64(max(0.1, seconds) * 1_000_000_000)
                try await Task.sleep(nanoseconds: nanoseconds)
                throw AIClassificationError.timeout
            }

            guard let result = try await group.next() else { throw AIClassificationError.timeout }
            group.cancelAll()
            return result
        }
    }
}

/// 发送到远程 AI 的最小请求体。
private struct RemoteAIClassificationRequest: Encodable {
    let title: String
    let redactedOCRText: String
    let createdAt: Date?
}

/// 远程 AI 的 JSON 响应结构。
private struct RemoteAIClassificationResponse: Decodable {
    let category: String
    let title: String?
    let tags: [String]?
    let documentDate: String?
    let amount: String?
    let issuer: String?
    let confidence: Double
    let reason: String?
}