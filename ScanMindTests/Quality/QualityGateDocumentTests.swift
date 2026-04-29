import Foundation
import XCTest

/// Epic L 文档型质量门禁测试。
///
/// 这些测试保证回归清单、Crash-free 验收、启动性能和内存泄漏检查不会只停留在任务状态，
/// 而是在仓库中保留可执行团队流程和明确阈值，便于发布前逐项复核。
final class QualityGateDocumentTests: XCTestCase {
    func testRegressionChecklistCoversCriticalMVPFlows() throws {
        let checklist = try RepositoryFileLocator.readUTF8(relativePath: "docs/regression-test-checklist.md")

        for keyword in ["108 份", "扫描", "OCR", "分类", "搜索", "iCloud", "订阅", "隐私", "20 页 PDF"] {
            XCTAssertTrue(checklist.contains(keyword), "回归清单缺少关键覆盖项：\(keyword)")
        }
    }

    func testCrashFreeAcceptanceDefinesMeasurableGate() throws {
        let acceptance = try RepositoryFileLocator.readUTF8(relativePath: "docs/crash-free-acceptance.md")

        for keyword in ["Crash-free sessions ≥ 99.5%", "0 个 P0", "TestFlight", "Xcode Organizer"] {
            XCTAssertTrue(acceptance.contains(keyword), "Crash-free 验收缺少量化项：\(keyword)")
        }
    }

    func testStartupPerformanceChecklistDefinesLaunchMetric() throws {
        let checklist = try RepositoryFileLocator.readUTF8(relativePath: "docs/app-startup-performance-testing.md")

        XCTAssertTrue(checklist.contains("XCTApplicationLaunchMetric"))
        XCTAssertTrue(checklist.contains("冷启动"))
        XCTAssertTrue(checklist.contains("首屏"))
    }

    func testMemoryLeakChecklistDefinesInstrumentsWorkflow() throws {
        let checklist = try RepositoryFileLocator.readUTF8(relativePath: "docs/memory-leak-checklist.md")

        for keyword in ["Leaks", "Allocations", "20 页 PDF", "OCR", "iCloud"] {
            XCTAssertTrue(checklist.contains(keyword), "内存泄漏清单缺少检查项：\(keyword)")
        }
    }

    func testAppStoreListingDefinesRequiredMetadata() throws {
        let listing = try RepositoryFileLocator.readUTF8(relativePath: "docs/app-store-listing.md")

        for keyword in [
            "ScanMind",
            "AI 扫描整理文档",
            "App Store 描述",
            "关键词",
            "https://www.scanmind.app/privacy",
            "com.example.scanmind.pro.monthly",
            "com.example.scanmind.pro.yearly",
            "自动续订"
        ] {
            XCTAssertTrue(listing.contains(keyword), "App Store 元数据缺少关键项：\(keyword)")
        }
    }

    func testAppIconAssetCatalogContainsSingle1024Icon() throws {
        let iconPath = "ScanMind/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
        let contentsPath = "ScanMind/Assets.xcassets/AppIcon.appiconset/Contents.json"
        let iconURL = try RepositoryFileLocator.url(relativePath: iconPath)
        let contents = try RepositoryFileLocator.readUTF8(relativePath: contentsPath)
        let pngData = try Data(contentsOf: iconURL)

        XCTAssertTrue(contents.contains("1024x1024"))
        XCTAssertTrue(contents.contains("universal"))
        XCTAssertGreaterThan(pngData.count, 1_024, "App Icon PNG 文件过小，可能生成失败。")

        // PNG IHDR 的宽高位于固定偏移，直接校验可避免测试依赖 UIKit 或 ImageIO。
        XCTAssertEqual(readBigEndianUInt32(from: pngData, offset: 16), 1_024)
        XCTAssertEqual(readBigEndianUInt32(from: pngData, offset: 20), 1_024)
    }

    func testEpicMOperationsDocumentsCoverBetaReviewReleaseAndRoadmap() throws {
        let visualAssets = try RepositoryFileLocator.readUTF8(relativePath: "docs/app-store-visual-assets.md")
        let betaOperations = try RepositoryFileLocator.readUTF8(relativePath: "docs/beta-feedback-operations.md")
        let releaseOperations = try RepositoryFileLocator.readUTF8(relativePath: "docs/release-operations.md")
        let roadmap = try RepositoryFileLocator.readUTF8(relativePath: "docs/roadmap-1.1.md")
        let feedbackPath = "docs/testflight-feedback-template.csv"
        let feedbackTemplate = try RepositoryFileLocator.readUTF8(relativePath: feedbackPath)

        XCTAssertTrue(visualAssets.contains("五张主截图"))
        XCTAssertTrue(visualAssets.contains("App 预览视频"))
        XCTAssertTrue(betaOperations.contains("至少 20 名外部测试者"))
        XCTAssertTrue(betaOperations.contains("P0 / P1 / P2 / P3"))
        XCTAssertTrue(feedbackTemplate.contains("tester_id,build_number,device_model"))
        XCTAssertTrue(releaseOperations.contains("提交 App Review"))
        XCTAssertTrue(releaseOperations.contains("Crash-free sessions"))
        XCTAssertTrue(roadmap.contains("批量导出实装"))
    }

    /// 从 PNG 二进制中按大端序读取 UInt32。
    ///
    /// - Parameters:
    ///   - data: PNG 文件数据。
    ///   - offset: UInt32 起始偏移。
    /// - Returns: 指定偏移处的大端 UInt32 值；数据不足时返回 0，便于测试给出明确断言失败。
    private func readBigEndianUInt32(from data: Data, offset: Int) -> UInt32 {
        guard data.count >= offset + 4 else { return 0 }

        return data[offset..<offset + 4].reduce(UInt32(0)) { partialResult, byte in
            (partialResult << 8) | UInt32(byte)
        }
    }
}