import Foundation
import StoreKit

/// StoreKit 购买流程的底层错误。
///
/// 主要用于把交易验证失败和商品缺失转换为用户可理解的购买失败提示。
enum StoreKitServiceError: LocalizedError, Equatable {
    case unverifiedTransaction
    case productUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .unverifiedTransaction:
            return "无法验证 App Store 返回的交易凭证。"
        case let .productUnavailable(productID):
            return "暂时无法加载订阅商品：\(productID)。"
        }
    }
}

/// StoreKit 购买结果。
///
/// 保留用户取消和 pending 两类非错误状态，避免 UI 把它们误展示为异常。
enum StoreKitPurchaseOutcome {
    case success(Transaction)
    case cancelled
    case pending
}

/// StoreKit 2 服务协议。
///
/// 生产实现调用 App Store；测试或预览可以替换该协议，避免 UI 和权益逻辑直接依赖系统购买弹窗。
@MainActor
protocol StoreKitServicing {
    func loadProducts(productIDs: [String]) async throws -> [Product]
    func purchase(_ product: Product) async throws -> StoreKitPurchaseOutcome
    func restorePurchases() async throws
    func currentEntitlements(productIDs: Set<String>) async -> [Transaction]
    func transactionUpdates(productIDs: Set<String>) -> AsyncStream<Transaction>
}

/// 基于 StoreKit 2 的真实订阅服务。
///
/// 该类型只负责商品、购买、恢复和交易验证；是否解锁 Pro 由 `EntitlementManager` 统一判断。
final class StoreKitService: StoreKitServicing {
    init() {}

    /// 从 App Store 或本地 StoreKit Configuration 加载商品信息。
    ///
    /// - Parameter productIDs: App Store Connect 中配置的商品 ID。
    /// - Returns: 按 ScanMind 订阅展示顺序排序的商品列表。
    func loadProducts(productIDs: [String]) async throws -> [Product] {
        let products = try await Product.products(for: productIDs)
        return products.sorted { left, right in
            Self.sortOrder(for: left.id) < Self.sortOrder(for: right.id)
        }
    }

    /// 发起购买并验证交易。
    ///
    /// - Parameter product: 用户选择的订阅商品。
    /// - Returns: 成功、取消或 pending 状态。
    /// - Throws: StoreKit 购买失败或交易验证失败时抛出错误。
    func purchase(_ product: Product) async throws -> StoreKitPurchaseOutcome {
        let result = try await product.purchase()
        switch result {
        case let .success(verificationResult):
            let transaction = try Self.checkVerified(verificationResult)
            await transaction.finish()
            return .success(transaction)
        case .userCancelled:
            return .cancelled
        case .pending:
            return .pending
        @unknown default:
            return .pending
        }
    }

    /// 触发系统恢复购买流程。
    ///
    /// 副作用：系统会与 App Store 同步收据，完成后调用方应重新读取当前权益。
    func restorePurchases() async throws {
        try await AppStore.sync()
    }

    /// 读取当前仍有效的订阅交易。
    ///
    /// 过期、被撤销或不属于 ScanMind 商品集合的交易会被过滤掉。
    func currentEntitlements(productIDs: Set<String>) async -> [Transaction] {
        var transactions: [Transaction] = []
        for await result in Transaction.currentEntitlements {
            guard let transaction = try? Self.checkVerified(result),
                  productIDs.contains(transaction.productID),
                  Self.isActive(transaction, now: Date())
            else { continue }

            transactions.append(transaction)
        }
        return transactions
    }

    /// 监听 StoreKit 交易更新。
    ///
    /// 调用方收到任一有效交易后应重新刷新完整权益，因为更新也可能意味着续订、撤销或过期状态变化。
    func transactionUpdates(productIDs: Set<String>) -> AsyncStream<Transaction> {
        AsyncStream { continuation in
            let task = Task {
                for await result in Transaction.updates {
                    guard let transaction = try? Self.checkVerified(result),
                          productIDs.contains(transaction.productID)
                    else { continue }

                    if Self.isActive(transaction, now: Date()) {
                        continuation.yield(transaction)
                    }
                    await transaction.finish()
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// 校验 StoreKit 签名结果。
    static func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case let .verified(safe):
            return safe
        case .unverified:
            throw StoreKitServiceError.unverifiedTransaction
        }
    }

    /// 判断交易在当前时间是否仍可解锁权益。
    static func isActive(_ transaction: Transaction, now: Date) -> Bool {
        guard transaction.revocationDate == nil else { return false }
        if let expirationDate = transaction.expirationDate {
            return expirationDate > now
        }
        return true
    }

    private static func sortOrder(for productID: String) -> Int {
        SubscriptionProductIdentifier(rawValue: productID)?.sortOrder ?? Int.max
    }
}