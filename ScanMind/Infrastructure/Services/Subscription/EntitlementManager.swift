import Combine
import Foundation
import StoreKit

/// 免费额度持久化存储。
///
/// 每个自然月单独计数；当月份变化时自动清零，避免旧月份的使用量影响新周期。
final class SubscriptionUsageStore {
    private enum Key {
        static let period = "subscriptionUsage.period"
        static let scanCount = "subscriptionUsage.scanCount"
        static let ocrCount = "subscriptionUsage.ocrCount"
    }

    private let userDefaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date

    /// 创建免费额度存储。
    ///
    /// - Parameters:
    ///   - userDefaults: 持久化容器，测试可传入独立 suite。
    ///   - calendar: 用于计算自然月边界。
    ///   - now: 当前时间提供者，便于单元测试模拟跨月。
    init(userDefaults: UserDefaults = .standard, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.userDefaults = userDefaults
        self.calendar = calendar
        self.now = now
    }

    /// 返回当前月份的额度快照。
    func snapshot() -> SubscriptionQuotaSnapshot {
        resetIfNeeded()
        return SubscriptionQuotaSnapshot(
            periodIdentifier: currentPeriodIdentifier(),
            scanCount: userDefaults.integer(forKey: Key.scanCount),
            ocrCount: userDefaults.integer(forKey: Key.ocrCount)
        )
    }

    /// 记录免费版功能使用次数。
    ///
    /// - Parameter features: 本次成功完成的功能项；同一数组中重复值会按多次计数。
    func consume(_ features: [SubscriptionUsageFeature]) -> SubscriptionQuotaSnapshot {
        resetIfNeeded()

        for feature in features {
            switch feature {
            case .scan:
                userDefaults.set(userDefaults.integer(forKey: Key.scanCount) + 1, forKey: Key.scanCount)
            case .ocr:
                userDefaults.set(userDefaults.integer(forKey: Key.ocrCount) + 1, forKey: Key.ocrCount)
            }
        }

        return snapshot()
    }

    /// 当前月份标识，格式固定为 `yyyy-MM`，用于跨月重置判断。
    private func currentPeriodIdentifier() -> String {
        let components = calendar.dateComponents([.year, .month], from: now())
        return String(format: "%04d-%02d", components.year ?? 0, components.month ?? 0)
    }

    /// 月份变化时清零计数。
    private func resetIfNeeded() {
        let period = currentPeriodIdentifier()
        guard userDefaults.string(forKey: Key.period) != period else { return }

        userDefaults.set(period, forKey: Key.period)
        userDefaults.set(0, forKey: Key.scanCount)
        userDefaults.set(0, forKey: Key.ocrCount)
    }
}

/// App 内订阅权益管理器。
///
/// 统一负责商品加载、购买/恢复、启动刷新、过期回退和免费额度判断；界面只读取 `isPro` 与展示模型。
@MainActor
final class EntitlementManager: ObservableObject {
    private enum Key {
        static let isPro = "subscription.isPro"
        static let activeProductID = "subscription.activeProductID"
        static let expirationDate = "subscription.expirationDate"
    }

    @Published private(set) var isPro: Bool
    @Published private(set) var activeProductID: String?
    @Published private(set) var subscriptionExpirationDate: Date?
    @Published private(set) var products: [SubscriptionProductDisplay]
    @Published private(set) var quotaSnapshot: SubscriptionQuotaSnapshot
    @Published private(set) var isLoadingProducts = false
    @Published private(set) var isPurchasing = false

    private let storeKitService: any StoreKitServicing
    private let usageStore: SubscriptionUsageStore
    private let userDefaults: UserDefaults
    private var storeKitProductsByID: [String: Product] = [:]
    private var transactionUpdatesTask: Task<Void, Never>?
    private var hasStarted = false

    private var productIDs: [String] {
        SubscriptionProductIdentifier.allCases.map(\.rawValue)
    }

    /// 创建权益管理器。
    ///
    /// - Parameters:
    ///   - storeKitService: StoreKit 服务实现。
    ///   - usageStore: 免费额度存储。
    ///   - userDefaults: Pro 权益缓存；仅用于启动前 UI 兜底，最终以 StoreKit 刷新结果为准。
    init(
        storeKitService: any StoreKitServicing = StoreKitService(),
        usageStore: SubscriptionUsageStore = SubscriptionUsageStore(),
        userDefaults: UserDefaults = .standard
    ) {
        self.storeKitService = storeKitService
        self.usageStore = usageStore
        self.userDefaults = userDefaults
        isPro = userDefaults.bool(forKey: Key.isPro)
        activeProductID = userDefaults.string(forKey: Key.activeProductID)
        subscriptionExpirationDate = userDefaults.object(forKey: Key.expirationDate) as? Date
        products = SubscriptionProductDisplay.fallbackProducts
        quotaSnapshot = usageStore.snapshot()
    }

    deinit {
        transactionUpdatesTask?.cancel()
    }

    /// 启动订阅系统。
    ///
    /// 副作用：加载商品、刷新当前权益，并监听后续交易更新；多次调用只会执行一次监听注册。
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        observeTransactionUpdates()
        await loadProducts()
        await refreshEntitlements()
    }

    /// 商品为空时重新加载，供付费墙展示前调用。
    func loadProductsIfNeeded() async {
        guard storeKitProductsByID.isEmpty else { return }
        await loadProducts()
    }

    /// 从 StoreKit 加载商品信息。
    ///
    /// 加载失败时保留本地兜底商品，确保付费墙仍能解释权益和订阅入口。
    func loadProducts() async {
        isLoadingProducts = true
        defer { isLoadingProducts = false }

        do {
            let loadedProducts = try await storeKitService.loadProducts(productIDs: productIDs)
            storeKitProductsByID = Dictionary(uniqueKeysWithValues: loadedProducts.map { ($0.id, $0) })
            products = loadedProducts.isEmpty ? SubscriptionProductDisplay.fallbackProducts : loadedProducts.map(Self.makeDisplayProduct)
        } catch {
            products = SubscriptionProductDisplay.fallbackProducts
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            AppLogger.subscription.error("订阅商品加载失败：\(safeDetail, privacy: .public)")
        }
    }

    /// 购买指定商品并刷新权益。
    ///
    /// - Parameter productID: 用户在付费墙中选择的商品 ID。
    /// - Returns: 可直接展示给用户的操作结果。
    func purchase(productID: String) async -> SubscriptionActionResult {
        if storeKitProductsByID[productID] == nil {
            await loadProducts()
        }

        guard let product = storeKitProductsByID[productID] else {
            return .failure(StoreKitServiceError.productUnavailable(productID).localizedDescription)
        }

        isPurchasing = true
        defer { isPurchasing = false }

        do {
            let outcome = try await storeKitService.purchase(product)
            switch outcome {
            case .success:
                await refreshEntitlements()
                return isPro ? .success() : .failure("购买已完成，但暂未读取到有效 Pro 权益，请稍后点击恢复购买。")
            case .cancelled:
                return .cancelled()
            case .pending:
                return .pending()
            }
        } catch {
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            AppLogger.subscription.error("订阅购买失败：\(safeDetail, privacy: .public)")
            return .failure(safeDetail)
        }
    }

    /// 恢复购买并刷新权益。
    ///
    /// - Returns: 根据恢复后权益状态生成的提示。
    func restorePurchases() async -> SubscriptionActionResult {
        isPurchasing = true
        defer { isPurchasing = false }

        do {
            try await storeKitService.restorePurchases()
            await refreshEntitlements()
            if isPro {
                return .success("已恢复你的 ScanMind Pro 订阅。")
            }
            return .failure("当前 Apple ID 未找到有效订阅，或订阅已过期。")
        } catch {
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            AppLogger.subscription.error("恢复购买失败：\(safeDetail, privacy: .public)")
            return .failure(safeDetail)
        }
    }

    /// 从 StoreKit 当前权益刷新 Pro 状态。
    ///
    /// 该方法会处理订阅过期：当 StoreKit 不再返回有效交易时，本地 `isPro` 会回到 false。
    func refreshEntitlements() async {
        let transactions = await storeKitService.currentEntitlements(productIDs: Set(productIDs))
        applyActiveEntitlements(transactions)
    }

    /// 判断当前用户是否可使用免费/Pro 功能。
    func canUse(_ feature: SubscriptionUsageFeature) -> Bool {
        isPro || quotaSnapshot.isAvailable(for: feature)
    }

    /// 记录一次免费额度使用。
    ///
    /// Pro 用户不消耗免费额度；免费用户只有在操作成功后才调用该方法。
    func consumeFreeUsage(_ features: [SubscriptionUsageFeature]) {
        guard !isPro, !features.isEmpty else { return }
        quotaSnapshot = usageStore.consume(features)
    }

    /// 刷新当前月份额度，通常在页面展示前调用。
    func refreshQuota() {
        quotaSnapshot = usageStore.snapshot()
    }

    private func observeTransactionUpdates() {
        transactionUpdatesTask?.cancel()
        let productIDSet = Set(productIDs)
        transactionUpdatesTask = Task { [weak self] in
            guard let self else { return }
            for await _ in storeKitService.transactionUpdates(productIDs: productIDSet) {
                await self.refreshEntitlements()
            }
        }
    }

    private func applyActiveEntitlements(_ transactions: [Transaction]) {
        let activeTransaction = transactions
            .filter { StoreKitService.isActive($0, now: Date()) }
            .sorted { left, right in
                (left.expirationDate ?? .distantFuture) > (right.expirationDate ?? .distantFuture)
            }
            .first

        let nextIsPro = activeTransaction != nil
        isPro = nextIsPro
        activeProductID = activeTransaction?.productID
        subscriptionExpirationDate = activeTransaction?.expirationDate

        // 本地缓存只用于下一次启动前的 UI 兜底；每次启动仍会通过 StoreKit 刷新真实权益。
        userDefaults.set(nextIsPro, forKey: Key.isPro)
        userDefaults.set(activeProductID, forKey: Key.activeProductID)
        if let subscriptionExpirationDate {
            userDefaults.set(subscriptionExpirationDate, forKey: Key.expirationDate)
        } else {
            userDefaults.removeObject(forKey: Key.expirationDate)
        }
    }

    private static func makeDisplayProduct(_ product: Product) -> SubscriptionProductDisplay {
        let identifier = SubscriptionProductIdentifier(rawValue: product.id)
        return SubscriptionProductDisplay(
            id: product.id,
            title: product.displayName.isEmpty ? (identifier?.title ?? "Pro 订阅") : product.displayName,
            priceText: product.displayPrice,
            periodText: identifier?.periodText ?? product.description,
            badgeText: identifier?.badgeText,
            sortOrder: identifier?.sortOrder ?? Int.max
        )
    }
}