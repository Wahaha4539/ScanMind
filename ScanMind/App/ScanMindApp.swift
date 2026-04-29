import SwiftData
import SwiftUI

/// ScanMind 的 SwiftUI 应用入口。
///
/// 负责创建全局 SwiftData 容器并注入应用依赖。初始化失败时会触发 `fatalError`，
/// 因为持久化容器不可用时应用无法安全继续读写扫描文档。
@main
struct ScanMindApp: App {
    private let modelContainer: ModelContainer
    @StateObject private var entitlementManager = EntitlementManager()

    init() {
        do {
            // UI 测试使用内存库，保证每次启动都是干净文档库，避免本机历史数据影响断言。
            let launchArguments = ProcessInfo.processInfo.arguments
            let isRunningUITests = launchArguments.contains("-ui-testing")
            modelContainer = try SwiftDataStoreFactory.makeModelContainer(inMemory: isRunningUITests)
            try SystemCategorySeeder.seed(in: modelContainer.mainContext)

            if launchArguments.contains("-ui-testing-seed-document") {
                try seedUITestDocumentIfNeeded()
            }
        } catch {
            fatalError("无法创建 SwiftData 容器：\(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            AppLockGateView {
                AppRouter()
            }
            .environment(\.appDependencies, .live)
            .environmentObject(entitlementManager)
            .task {
                await entitlementManager.start()
            }
        }
        .modelContainer(modelContainer)
    }

    /// 写入 UI 测试专用文档种子。
    ///
    /// 副作用：仅在 `-ui-testing-seed-document` 启动参数存在时向内存 SwiftData 容器写入一份文档。
    private func seedUITestDocumentIfNeeded() throws {
        let context = modelContainer.mainContext
        let document = ScanDocument(
            title: "UI 测试文档",
            source: .camera,
            categoryId: "receipt"
        )
        context.insert(document)
        try context.save()
    }
}