import XCTest
@testable import ScanMind

/// 订阅沙盒配置测试。
///
/// 这些测试不触发真实 App Store 弹窗，而是校验本地 StoreKit Configuration、共享 Scheme
/// 和沙盒验收文档是否覆盖购买、续订、过期、恢复四个关键生命周期场景。
final class SubscriptionSandboxConfigurationTests: XCTestCase {
    func testStoreKitConfigurationContainsExpectedSubscriptionProducts() throws {
        let productsByID = try subscriptionsByProductID()
        let expectedProductIDs = Set(SubscriptionProductIdentifier.allCases.map(\.rawValue))

        XCTAssertEqual(Set(productsByID.keys), expectedProductIDs)

        let monthlyID = SubscriptionProductIdentifier.monthly.rawValue
        XCTAssertEqual(productsByID[monthlyID]?.recurringSubscriptionPeriod, "P1M")
        XCTAssertEqual(productsByID[monthlyID]?.displayPrice, "22.00")
        XCTAssertEqual(productsByID[monthlyID]?.type, "RecurringSubscription")

        let yearlyID = SubscriptionProductIdentifier.yearly.rawValue
        XCTAssertEqual(productsByID[yearlyID]?.recurringSubscriptionPeriod, "P1Y")
        XCTAssertEqual(productsByID[yearlyID]?.displayPrice, "168.00")
        XCTAssertEqual(productsByID[yearlyID]?.type, "RecurringSubscription")
    }

    func testSharedSchemeUsesLocalStoreKitConfiguration() throws {
        let rootURL = try projectRoot()
        let schemeURL = rootURL.appendingPathComponent("ScanMind.xcodeproj/xcshareddata/xcschemes/ScanMind.xcscheme")
        let scheme = try String(contentsOf: schemeURL, encoding: .utf8)

        XCTAssertTrue(scheme.contains("StoreKitConfigurationFileReference"))
        XCTAssertTrue(scheme.contains("container:ScanMind/ScanMind.storekit"))
    }

    func testSandboxChecklistCoversPurchaseRenewalExpirationAndRestore() throws {
        let rootURL = try projectRoot()
        let checklistURL = rootURL.appendingPathComponent("docs/subscription-sandbox-testing.md")
        let checklist = try String(contentsOf: checklistURL, encoding: .utf8)

        // L-08 的真实沙盒验收需要人工或 macOS StoreKit Test 执行；这里先固定必测生命周期项。
        for keyword in ["购买", "续订", "过期", "恢复"] {
            XCTAssertTrue(checklist.contains(keyword), "缺少订阅沙盒场景：\(keyword)")
        }
    }

    private func subscriptionsByProductID() throws -> [String: SandboxSubscription] {
        let rootURL = try projectRoot()
        let storeKitURL = rootURL.appendingPathComponent("ScanMind/ScanMind.storekit")
        let data = try Data(contentsOf: storeKitURL)
        let configuration = try JSONDecoder().decode(SandboxStoreKitConfiguration.self, from: data)
        return Dictionary(uniqueKeysWithValues: configuration.allSubscriptions.map { ($0.productID, $0) })
    }

    /// 从当前测试文件向上查找项目根目录，避免依赖 Xcode 测试运行时的工作目录。
    private func projectRoot(filePath: String = #filePath) throws -> URL {
        var currentURL = URL(fileURLWithPath: filePath).deletingLastPathComponent()
        while currentURL.path != currentURL.deletingLastPathComponent().path {
            let markerURL = currentURL.appendingPathComponent("ScanMind/ScanMind.storekit")
            if FileManager.default.fileExists(atPath: markerURL.path) {
                return currentURL
            }
            currentURL.deleteLastPathComponent()
        }
        throw SubscriptionSandboxConfigurationError.projectRootNotFound
    }
}

/// 本地 StoreKit Configuration 的最小解码模型，只保留沙盒验收需要校验的字段。
private struct SandboxStoreKitConfiguration: Decodable {
    let subscriptionGroups: [SandboxSubscriptionGroup]

    var allSubscriptions: [SandboxSubscription] {
        subscriptionGroups.flatMap(\.subscriptions)
    }
}

private struct SandboxSubscriptionGroup: Decodable {
    let subscriptions: [SandboxSubscription]
}

private struct SandboxSubscription: Decodable {
    let productID: String
    let recurringSubscriptionPeriod: String
    let displayPrice: String
    let type: String
}

private enum SubscriptionSandboxConfigurationError: LocalizedError {
    case projectRootNotFound

    var errorDescription: String? {
        "无法从测试文件路径定位 ScanMind 项目根目录。"
    }
}