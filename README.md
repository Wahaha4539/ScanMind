# ScanMind iOS 项目骨架

ScanMind 是一个基于 SwiftUI、SwiftData、VisionKit 和 Vision 的文档扫描 MVP。当前阶段聚焦项目骨架、三 Tab 导航、扫描/OCR 服务边界和本地持久化模型。

## 已创建内容

```text
ScanMind.xcodeproj/                 # 可由 Xcode 打开的 iOS App 工程骨架
ScanMind/
  App/                              # SwiftUI 应用入口
  Presentation/Navigation/          # AppRouter 与底部三 Tab 导航
  Presentation/DesignSystem/        # Design Tokens（颜色/字体/间距/圆角）
  Presentation/Home/                # 文档库占位 UI
  Domain/Models/                    # 扫描、OCR、状态等领域模型
  Domain/Errors/                    # 统一 AppError
  Domain/Repositories/              # DocumentRepository 协议
  Domain/Storage/                   # FileStore 协议与路径类型
  Data/Repositories/                # SwiftData 仓储实现
  Data/SwiftData/                   # SwiftData @Model 数据模型与容器工厂
  Infrastructure/                   # 依赖注入入口
  Infrastructure/Logging/           # AppLogger（os.Logger）
  Infrastructure/Storage/           # 本地文件存储实现
  Infrastructure/Services/Scan/     # 扫描服务协议与 VisionKit 实现骨架
  Infrastructure/Services/OCR/      # OCR 服务协议与 Vision 实现骨架
  Info.plist                        # 相机、相册权限与基础 App 配置
ScanMindTests/                      # XCTest 单元测试
Configs/                            # Debug/Release xcconfig
.swiftlint.yml                      # SwiftLint 规则
```

## 数据模型边界

- **SwiftData**：作为 iOS 17+ 的默认持久化方案，包含 `ScanDocument`、`ScanPage`、`DocumentCategory`、`DocumentTag`、`OCRTextBlock`、`OCRLine`。
- **Core Data**：已从骨架中移除，MVP 阶段统一使用 SwiftData，减少双持久化方案的维护成本。
- **图像文件**：模型只保存本地文件 URL/文件名，不把图片二进制直接写入数据库，避免数据库膨胀。

## 服务接口边界

- `ScanCaptureService`：负责从系统扫描 UI 获取页面图像并返回元数据。
- `VisionKitScanCaptureService`：基于 `VNDocumentCameraViewController` 的 iOS 实现骨架。
- `OCRService`：负责将页面图像转换为结构化文本结果。
- `VisionOCRService`：基于 Apple Vision 的文字识别实现骨架。
- `DocumentRepository`：定义文档 CRUD、软删除和 30 天清理边界。
- `SwiftDataDocumentRepository`：基于 SwiftData `ModelContext` 的仓储实现。
- `FileStore` / `LocalFileStore`：按 `{docID}/original|pdf|thumb/` 规则管理原图、PDF 和缩略图。

## 开发说明

1. 使用 macOS 和 Xcode 15+ 打开 `ScanMind.xcodeproj`。
2. 真机调试前，需要在 Xcode Target 的 Signing & Capabilities 中填写自己的 Bundle ID 和 Apple Developer Team。仓库不会硬编码个人 Team ID。
3. Debug/Release 已接入 `Configs/Debug.xcconfig` 与 `Configs/Release.xcconfig`，后续通用构建开关优先放入对应 xcconfig。
4. 如本机安装了 SwiftLint，可使用仓库根目录的 `.swiftlint.yml` 检查 `ScanMind/` 下的 Swift 代码。
5. 当前 Windows 环境无法直接运行 `xcodebuild`，最终编译仍需在 macOS/Xcode 环境验证。

## 后续建议

1. 接入实际扫描按钮时，需要从 SwiftUI 获取 `UIViewController` presenter，再调用 `ScanCaptureService`。
2. 将扫描结果写入 SwiftData，并在 OCR 完成后调用 `ScanPage.applyOCRResult(_:)` 回填结构化文本。
3. 下一步接入 `ScanView`，提供扫描、相册导入和文件导入三个入口。
