# Epic I：iCloud / CloudKit 同步方案记录

## 技术选型

- MVP 采用 **SwiftData 本地存储 + CloudKit 私有数据库手动同步**。
- 暂不启用 SwiftData 原生 CloudKit 自动同步：当前模型包含本地文件路径、软删除、OCR 后台写回与文件资产，手动同步更容易控制 PDF/缩略图 `CKAsset`、冲突合并和调试状态。
- CloudKit Container：`iCloud.com.example.scanmind`，已写入 `ScanMind/ScanMind.entitlements` 与运行时配置。

## 同步范围

- 元数据：标题、分类、标签、星标、文档日期、创建/更新时间、软删除状态。
- OCR：同步 `ScanDocument.ocrText`，不在日志和调试摘要中输出全文。
- 文件：PDF 与缩略图使用 `CKAsset`；单个资产超过 50 MB 时跳过并提示。

## 冲突与失败处理

- 冲突规则：`updatedAt` 较新的端优先；标签做去重合并，避免任一设备的标签丢失。
- 网络失败：对 CloudKit 网络/限流/服务不可用错误执行最多 3 次指数退避重试，并尊重 `CKErrorRetryAfterKey`。
- 删除同步：软删除状态参与同步，其他设备收到后进入回收站；永久删除仍是本机清理行为，云端硬删除留到后续版本细化。

## 调试入口

- “我的 → iCloud 同步”提供开发阶段 Debug 页面。
- 页面包含账号状态、同步开关、立即同步、失败重试、状态统计、最近同步结果、大文件限制提示。

## 真机验证说明

- 需要有效 Apple Developer Team、真实 iCloud 登录设备，并在 Xcode/Developer Portal 中确认 CloudKit Container 已创建。
- 双设备真机测试无法在当前代码环境执行，任务表中保留为真机阶段跳过项。
