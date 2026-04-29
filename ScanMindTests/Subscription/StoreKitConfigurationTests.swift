import XCTest
@testable import ScanMind

/// StoreKit 本地配置一致性测试。
///
/// 当前环境无法直接运行 StoreKit 沙盒购买弹窗，因此先把可自动化部分固定下来：
/// 本地 StoreKit 配置必须包含月/年订阅，Product ID 必须与运行时代码一致，购买/恢复文案必须覆盖沙盒结果。
final class StoreKitConfigurationTests: XCTestCase {
    func testStoreKitConfigurationContainsExpectedSubscriptionProducts() throws {
        let configuration = try StoreKitConfiguration.load()
        let subscriptions = configuration.subscriptionGroups.flatMap(\.subscriptions)
        let subscriptionsByID = Dictionary(uniqueKeysWithValues: subscriptions.map { ($0.productID, $0) })
        let expectedProductIDs = Set(SubscriptionProductIdentifier.allCases.map(\.rawValue))

        XCTAssertEqual(Set(subscriptionsByID.keys), expectedProductIDs)
        XCTAssertEqual(subscriptionsByID[SubscriptionProductIdentifier.monthly.rawValue]?.recurringSubscriptionPeriod, "P1M")
        XCTAssertEqual(subscriptionsByID[SubscriptionProductIdentifier.yearly.rawValue]?.recurringSubscriptionPeriod, "P1Y")
    }

    func testStoreKitConfigurationHasLocalizedSandboxProducts() throws {
        let configuration = try StoreKitConfiguration.load()
        let subscriptions = configuration.subscriptionGroups.flatMap(\.subscriptions)

        for subscription in subscriptions {
            let locales = Set(subscription.localizations.map(\.locale))
            XCTAssertTrue(locales.isSuperset(of: ["zh_CN", "en_US"]), "订阅商品缺少中英文沙盒本地化：\(subscription.productID)")
            XCTAssertFalse(subscription.displayPrice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    func testSubscriptionActionMessagesCoverSandboxOutcomes() {
        let results: [SubscriptionActionResult] = [
            .success("沙盒购买成功。"),
            .cancelled(),
            .pending(),
            .failure("沙盒订阅已过期或恢复失败。")
        ]

        XCTAssertEqual(Set(results.map(\.kind)), [.success, .cancelled, .pending, .failure])
        XCTAssertTrue(SubscriptionActionResult.pending().message.contains("等待"))
        XCTAssertTrue(SubscriptionActionResult.cancelled().message.contains("没有被扣费"))
    }

    func testSandboxLifecycleChecklistIsDocumented() throws {
        let checklist = try RepositoryFileLocator.readUTF8(relativePath: "docs/subscription-sandbox-testing.md")

        for keyword in ["购买", "续订", "过期", "恢复", "ScanMind.storekit"] {
            XCTAssertTrue(checklist.contains(keyword), "订阅沙盒清单缺少关键场景：\(keyword)")
        }
    }
}

/// StoreKit 配置文件的最小可解码视图。
private struct StoreKitConfiguration: Decodable {
    let subscriptionGroups: [StoreKitSubscriptionGroup]

    /// 从仓库中的 `ScanMind.storekit` 读取配置。
    static func load() throws -> StoreKitConfiguration {
        let fileURL = try RepositoryFileLocator.url(relativePath: "ScanMind/ScanMind.storekit")
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(StoreKitConfiguration.self, from: data)
    }
}

/// StoreKit 订阅组配置。
private struct StoreKitSubscriptionGroup: Decodable {
    let subscriptions: [StoreKitSubscription]
}

/// StoreKit 单个自动续订订阅配置。
private struct StoreKitSubscription: Decodable {
    let productID: String
    let displayPrice: String
    let recurringSubscriptionPeriod: String
    let localizations: [StoreKitSubscriptionLocalization]
}

/// StoreKit 商品本地化配置。
private struct StoreKitSubscriptionLocalization: Decodable {
    let locale: String
}