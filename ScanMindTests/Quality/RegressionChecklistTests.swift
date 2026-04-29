import XCTest

/// 回归测试清单覆盖度测试。
///
/// 该测试不替代真机手工回归，而是确保 `docs/regression-test-checklist.md` 持续覆盖
/// 扫描、OCR、搜索、分类、同步、订阅、隐私等 MVP 高风险路径。
final class RegressionChecklistTests: XCTestCase {
    func testRegressionChecklistCoversCriticalProductAreas() throws {
        let checklist = try regressionChecklistContent()
        let requiredKeywords = [
            "扫描",
            "相册导入",
            "文件导入",
            "PDF",
            "OCR",
            "搜索",
            "自动分类",
            "iCloud",
            "订阅",
            "隐私",
            "离线",
            "性能"
        ]

        for keyword in requiredKeywords {
            XCTAssertTrue(checklist.contains(keyword), "回归清单缺少关键覆盖项：\(keyword)")
        }
    }

    func testRegressionChecklistDefinesReleaseGates() throws {
        let checklist = try regressionChecklistContent()

        // 发布前必须有明确的准入/阻断标准，避免回归清单只罗列功能而无法指导是否可发布。
        for keyword in ["P0", "P1", "阻断发布", "通过标准"] {
            XCTAssertTrue(checklist.contains(keyword), "回归清单缺少发布门禁：\(keyword)")
        }
    }

    private func regressionChecklistContent() throws -> String {
        let rootURL = try projectRoot()
        let checklistURL = rootURL.appendingPathComponent("docs/regression-test-checklist.md")
        return try String(contentsOf: checklistURL, encoding: .utf8)
    }

    /// 从测试文件向上定位项目根目录，兼容 Xcode 与命令行测试的不同工作目录。
    private func projectRoot(filePath: String = #filePath) throws -> URL {
        var currentURL = URL(fileURLWithPath: filePath).deletingLastPathComponent()
        while currentURL.path != currentURL.deletingLastPathComponent().path {
            let markerURL = currentURL.appendingPathComponent("docs/TASKS.md")
            if FileManager.default.fileExists(atPath: markerURL.path) {
                return currentURL
            }
            currentURL.deleteLastPathComponent()
        }
        throw RegressionChecklistError.projectRootNotFound
    }
}

private enum RegressionChecklistError: LocalizedError {
    case projectRootNotFound

    var errorDescription: String? {
        "无法从测试文件路径定位 ScanMind 项目根目录。"
    }
}