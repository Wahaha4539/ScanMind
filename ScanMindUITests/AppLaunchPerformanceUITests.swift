import XCTest

/// App 启动性能 UI 测试。
///
/// 使用 XCTest 的 `XCTApplicationLaunchMetric` 记录冷启动指标；运行在 `-ui-testing` 内存库模式，
/// 避免本机历史文档影响首屏加载结果。
final class AppLaunchPerformanceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 记录冷启动耗时，后续在 Xcode 中设定 baseline 后可作为发布前回归门禁。
    func testColdLaunchPerformance() throws {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication()
            app.launchArguments = ["-ui-testing"]
            app.launch()
        }
    }
}