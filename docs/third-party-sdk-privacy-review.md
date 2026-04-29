# ScanMind 第三方 SDK 隐私审查

## 审查结论

MVP 当前未集成第三方 SDK。项目使用的能力均来自 Apple 系统框架或 Swift 标准库生态，因此不存在第三方广告、分析、归因或崩溃采集 SDK 的额外数据共享。

## 已使用的系统框架

| 框架/能力               | 用途             | 隐私注意事项                                          |
| ----------------------- | ---------------- | ----------------------------------------------------- |
| SwiftUI / SwiftData     | UI 与本地持久化  | 数据保存在 App 沙盒内                                 |
| VisionKit               | 系统文档扫描器   | 需要相机权限；扫描结果进入本机临时目录后再保存        |
| Vision                  | 本地 OCR         | 默认在设备本地处理，不上传 OCR 全文                   |
| PhotosUI                | 用户选择相册图片 | 仅读取用户选择的图片                                  |
| PDFKit / UIKit Activity | PDF 预览与分享   | 分享动作由用户主动触发                                |
| CloudKit                | 可选 iCloud 同步 | 默认关闭；开启后保存到用户私有数据库                  |
| StoreKit                | 订阅购买与恢复   | 用于 Pro 权益判断                                     |
| LocalAuthentication     | Face ID / 设备锁 | 仅返回认证结果，不获取生物特征数据                    |
| OSLog                   | 诊断日志         | 已加入 `AppLogSanitizer`，避免输出 OCR 全文或敏感标识 |

## 后续新增 SDK 准入要求

新增第三方 SDK 前必须完成以下检查：

1. 确认 SDK 是否收集、共享或追踪用户数据。
2. 审核 SDK 隐私清单（Privacy Manifest）和数据用途声明。
3. 更新 `docs/app-privacy-checklist.md` 与隐私政策网页。
4. 若 SDK 会上传用户内容、标识符或诊断数据，必须提供用户可理解的开关或明确告知。
5. 禁止在未审查前接入广告、跨 App 追踪或无关分析 SDK。
