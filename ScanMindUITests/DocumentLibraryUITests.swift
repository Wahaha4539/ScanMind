import XCTest

/// 文档库主流程 UI 测试。
///
/// 这些用例从空的内存 SwiftData 容器启动 App，覆盖文档库空状态、列表/网格切换，以及回收站入口。
final class DocumentLibraryUITests: XCTestCase {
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

    /// 验证新用户打开文档库时能看到扫描引导空状态，并可切换展示模式。
    func testLibraryEmptyStateAndDisplayToggle() throws {
        let app = try XCTUnwrap(app)
        app.launch()

        XCTAssertTrue(app.staticTexts["暂无扫描文档"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["切换到网格视图"].exists)

        app.buttons["切换到网格视图"].tap()

        XCTAssertTrue(app.buttons["切换到列表视图"].waitForExistence(timeout: 1))
    }

    /// 验证“我的”页可以进入回收站，并在无删除文档时显示空状态。
    func testProfileCanOpenTrashEmptyState() throws {
        let app = try XCTUnwrap(app)
        app.launch()

        app.tabBars.buttons["我的"].tap()
        app.buttons["回收站"].tap()

        XCTAssertTrue(app.staticTexts["回收站为空"].waitForExistence(timeout: 3))
    }

    /// 验证删除文档会从文档库移出，并能在回收站中看到。
    func testDeletingDocumentMovesItToTrash() throws {
        let app = try XCTUnwrap(app)
        app.launchArguments.append("-ui-testing-seed-document")
        app.launch()

        XCTAssertTrue(app.staticTexts["UI 测试文档"].waitForExistence(timeout: 3))
        app.staticTexts["UI 测试文档"].tap()

        app.buttons["更多操作"].tap()
        app.buttons["删除文档"].tap()
        app.buttons["移到回收站"].tap()

        XCTAssertTrue(app.staticTexts["暂无扫描文档"].waitForExistence(timeout: 3))

        app.tabBars.buttons["我的"].tap()
        app.buttons["回收站"].tap()

        XCTAssertTrue(app.staticTexts["UI 测试文档"].waitForExistence(timeout: 3))
    }
}