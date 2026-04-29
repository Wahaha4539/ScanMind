import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// 应用级依赖容器。
///
/// 使用轻量闭包工厂，避免在骨架阶段引入复杂 DI 框架；后续测试可替换为 Mock 服务。
struct AppDependencies {
    let makeOCRService: @Sendable () -> any OCRService
    let makeClassificationService: @Sendable () -> any AIClassificationService

#if canImport(UIKit)
    let makeScanCaptureService: @MainActor (UIViewController?) -> any ScanCaptureService

    init(
        makeOCRService: @escaping @Sendable () -> any OCRService,
        makeClassificationService: @escaping @Sendable () -> any AIClassificationService,
        makeScanCaptureService: @escaping @MainActor (UIViewController?) -> any ScanCaptureService
    ) {
        self.makeOCRService = makeOCRService
        self.makeClassificationService = makeClassificationService
        self.makeScanCaptureService = makeScanCaptureService
    }
#else
    init(
        makeOCRService: @escaping @Sendable () -> any OCRService,
        makeClassificationService: @escaping @Sendable () -> any AIClassificationService
    ) {
        self.makeOCRService = makeOCRService
        self.makeClassificationService = makeClassificationService
    }
#endif
}

extension AppDependencies {
#if canImport(UIKit)
    /// 真实运行环境使用的依赖。
    static let live = AppDependencies(
        makeOCRService: { VisionOCRService() },
        makeClassificationService: { ClassificationPipelineService.live() },
        makeScanCaptureService: { presenter in
            VisionKitScanCaptureService(presenter: presenter)
        }
    )

    /// SwiftUI Preview 或早期 UI 占位使用的依赖。
    static let preview = AppDependencies(
        makeOCRService: { VisionOCRService() },
        makeClassificationService: { LocalAIClassificationService() },
        makeScanCaptureService: { _ in
            VisionKitScanCaptureService(presenter: nil)
        }
    )
#else
    /// 真实运行环境使用的依赖。
    static let live = AppDependencies(
        makeOCRService: { VisionOCRService() },
        makeClassificationService: { ClassificationPipelineService.live() }
    )

    /// SwiftUI Preview 或早期 UI 占位使用的依赖。
    static let preview = AppDependencies(
        makeOCRService: { VisionOCRService() },
        makeClassificationService: { LocalAIClassificationService() }
    )
#endif
}

private struct AppDependenciesKey: EnvironmentKey {
    static let defaultValue: AppDependencies = .preview
}

extension EnvironmentValues {
    /// SwiftUI 环境中的应用依赖入口。
    var appDependencies: AppDependencies {
        get { self[AppDependenciesKey.self] }
        set { self[AppDependenciesKey.self] = newValue }
    }
}