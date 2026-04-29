import XCTest

/// StoreKit 付费墙 UI 测试。
///
/// 使用 UI 测试模式启动 App，验证订阅入口、商品展示和恢复购买按钮可见；真实购买结果由 StoreKit 沙盒/本地配置手动覆盖。
final class SubscriptionPaywallUITests: XCTestCase {
    private var app: XCUIApplication?

    override func setUpWithError() throws {
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launchArguments.append("-ui-testing")
        self.app = app
    }

    override func tearDownWithError() throws {
        app = nil
    }

    /// 验证“我的 > Pro 订阅”可以打开 StoreKit 付费墙并展示月/年订阅入口。
    func testProfileOpensStoreKitPaywall() throws {
        let app = try XCTUnwrap(app)
        app.launch()

        app.tabBars.buttons["我的"].tap()
        app.buttons["Pro 订阅"].tap()

        XCTAssertTrue(app.staticTexts["ScanMind Pro"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["月订阅"].exists)
        XCTAssertTrue(app.staticTexts["年订阅"].exists)
        XCTAssertTrue(app.buttons["恢复购买"].exists)
    }

    /// 验证免费用户点击 iCloud 同步入口会触发对应付费墙，而不是直接进入同步 Debug 页。
    func testCloudSyncEntryShowsPaywallForFreeUser() throws {
        let app = try XCTUnwrap(app)
        app.launch()

        app.tabBars.buttons["我的"].tap()
        app.buttons["iCloud 同步"].tap()

        XCTAssertTrue(app.staticTexts["解锁 iCloud 同步"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["在所有 Apple 设备上访问你的文档、OCR 文本和 PDF。"].exists)
    }
}