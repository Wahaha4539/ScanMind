import Foundation

/// ScanMind Pro 订阅商品标识。
///
/// 这些 ID 需要同时保持在 App Store Connect、`ScanMind.storekit` 和 StoreKit 运行时代码中一致。
enum SubscriptionProductIdentifier: String, CaseIterable, Codable, Sendable {
    case monthly = "com.example.scanmind.pro.monthly"
    case yearly = "com.example.scanmind.pro.yearly"

    var title: String {
        switch self {
        case .monthly:
            return "月订阅"
        case .yearly:
            return "年订阅"
        }
    }

    var periodText: String {
        switch self {
        case .monthly:
            return "每月自动续订"
        case .yearly:
            return "每年自动续订"
        }
    }

    var fallbackPriceText: String {
        switch self {
        case .monthly:
            return "¥22 / 月"
        case .yearly:
            return "¥168 / 年"
        }
    }

    var badgeText: String? {
        switch self {
        case .monthly:
            return nil
        case .yearly:
            return "推荐"
        }
    }

    var sortOrder: Int {
        switch self {
        case .monthly:
            return 0
        case .yearly:
            return 1
        }
    }
}

/// Pro 付费墙展示的核心权益。
///
/// 仅包含 MVP 中已经规划或已有入口的能力，避免付费墙承诺尚未设计的功能。
enum ProEntitlementBenefit: String, CaseIterable, Identifiable, Sendable {
    case unlimitedScanAndOCR
    case cloudSync
    case batchExport
    case fullTextSearch
    case smartClassification

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unlimitedScanAndOCR:
            return "无限扫描与 OCR"
        case .cloudSync:
            return "iCloud 多设备同步"
        case .batchExport:
            return "批量导出 PDF"
        case .fullTextSearch:
            return "完整 OCR 全文搜索"
        case .smartClassification:
            return "智能分类与标签推荐"
        }
    }

    var detail: String {
        switch self {
        case .unlimitedScanAndOCR:
            return "不再受每月 20 次免费额度限制，适合持续归档票据、合同和证件。"
        case .cloudSync:
            return "通过用户私有 iCloud 数据库同步元数据、OCR 文本、PDF 和缩略图。"
        case .batchExport:
            return "后续批量导出入口会使用同一 Pro 权益判断。"
        case .fullTextSearch:
            return "搜索标题、标签、分类和 OCR 全文，快速定位旧文档。"
        case .smartClassification:
            return "保存时自动推荐分类、标题和标签，减少手动整理成本。"
        }
    }

    var systemImage: String {
        switch self {
        case .unlimitedScanAndOCR:
            return "doc.text.viewfinder"
        case .cloudSync:
            return "icloud"
        case .batchExport:
            return "square.and.arrow.up.on.square"
        case .fullTextSearch:
            return "text.magnifyingglass"
        case .smartClassification:
            return "sparkles"
        }
    }
}

/// 免费版按月计数的功能项。
///
/// 目前按“文档/操作次数”计数，而不是页数计数，和设计文档中的“每月 20 份”保持一致。
enum SubscriptionUsageFeature: String, CaseIterable, Identifiable, Codable, Sendable {
    case scan
    case ocr

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scan:
            return "扫描/导入"
        case .ocr:
            return "OCR 识别"
        }
    }

    var monthlyFreeLimit: Int { 20 }
}

/// 当前自然月的免费额度快照。
///
/// 该值类型只负责展示和判断，不直接读写持久化，便于 UI 与单元测试复用。
struct SubscriptionQuotaSnapshot: Equatable, Sendable {
    let periodIdentifier: String
    let scanCount: Int
    let ocrCount: Int
    let scanLimit: Int
    let ocrLimit: Int

    init(
        periodIdentifier: String,
        scanCount: Int = 0,
        ocrCount: Int = 0,
        scanLimit: Int = SubscriptionUsageFeature.scan.monthlyFreeLimit,
        ocrLimit: Int = SubscriptionUsageFeature.ocr.monthlyFreeLimit
    ) {
        self.periodIdentifier = periodIdentifier
        self.scanCount = scanCount
        self.ocrCount = ocrCount
        self.scanLimit = scanLimit
        self.ocrLimit = ocrLimit
    }

    func usedCount(for feature: SubscriptionUsageFeature) -> Int {
        switch feature {
        case .scan:
            return scanCount
        case .ocr:
            return ocrCount
        }
    }

    func limit(for feature: SubscriptionUsageFeature) -> Int {
        switch feature {
        case .scan:
            return scanLimit
        case .ocr:
            return ocrLimit
        }
    }

    func remainingCount(for feature: SubscriptionUsageFeature) -> Int {
        max(0, limit(for: feature) - usedCount(for: feature))
    }

    func isAvailable(for feature: SubscriptionUsageFeature) -> Bool {
        remainingCount(for: feature) > 0
    }
}

/// 付费墙触发原因。
///
/// 页面根据触发点显示不同标题和说明，帮助用户理解为什么此处需要 Pro 权益。
enum PaywallTriggerReason: String, Identifiable, Sendable {
    case manual
    case scanQuotaExceeded
    case ocrQuotaExceeded
    case cloudSync
    case batchExport

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual:
            return "升级 ScanMind Pro"
        case .scanQuotaExceeded:
            return "本月免费扫描额度已用完"
        case .ocrQuotaExceeded:
            return "本月免费 OCR 额度已用完"
        case .cloudSync:
            return "解锁 iCloud 同步"
        case .batchExport:
            return "批量导出是 Pro 功能"
        }
    }

    var detail: String {
        switch self {
        case .manual:
            return "解锁无限扫描、OCR、iCloud 同步和批量导出。"
        case .scanQuotaExceeded:
            return "免费版每月可扫描或导入 20 份文档，升级后不再限制。"
        case .ocrQuotaExceeded:
            return "免费版每月可执行 20 次 OCR，升级后可持续识别新文档。"
        case .cloudSync:
            return "在所有 Apple 设备上访问你的文档、OCR 文本和 PDF。"
        case .batchExport:
            return "Pro 支持后续批量导出多份 PDF，适合报销和归档场景。"
        }
    }

    var systemImage: String {
        switch self {
        case .manual:
            return "crown"
        case .scanQuotaExceeded:
            return "doc.text.viewfinder"
        case .ocrQuotaExceeded:
            return "text.viewfinder"
        case .cloudSync:
            return "icloud"
        case .batchExport:
            return "square.and.arrow.up.on.square"
        }
    }
}

/// 付费墙展示的商品信息。
///
/// UI 使用该轻量模型而不是直接持有 StoreKit `Product`，便于 StoreKit 加载失败或 UI 测试时使用本地兜底展示。
struct SubscriptionProductDisplay: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let priceText: String
    let periodText: String
    let badgeText: String?
    let sortOrder: Int

    static var fallbackProducts: [SubscriptionProductDisplay] {
        SubscriptionProductIdentifier.allCases
            .sorted { $0.sortOrder < $1.sortOrder }
            .map { identifier in
                SubscriptionProductDisplay(
                    id: identifier.rawValue,
                    title: identifier.title,
                    priceText: identifier.fallbackPriceText,
                    periodText: identifier.periodText,
                    badgeText: identifier.badgeText,
                    sortOrder: identifier.sortOrder
                )
            }
    }
}

/// 购买或恢复操作的 UI 结果。
///
/// 将取消、失败、pending 和成功统一成可展示文案，确保所有 StoreKit 状态都有明确反馈。
struct SubscriptionActionResult: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case success
        case cancelled
        case pending
        case failure
    }

    let kind: Kind
    let title: String
    let message: String

    static func success(_ message: String = "Pro 权益已解锁。") -> Self {
        Self(kind: .success, title: "订阅已生效", message: message)
    }

    static func cancelled() -> Self {
        Self(kind: .cancelled, title: "已取消购买", message: "你没有被扣费，可以稍后再次订阅。")
    }

    static func pending() -> Self {
        Self(kind: .pending, title: "购买待确认", message: "交易正在等待批准或处理，完成后会自动刷新 Pro 权益。")
    }

    static func failure(_ message: String) -> Self {
        Self(kind: .failure, title: "订阅操作失败", message: message)
    }
}