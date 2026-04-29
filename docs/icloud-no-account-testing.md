# ScanMind iCloud 未登录测试说明

> 对应 `docs/TASKS.md` 的 L-07：iCloud 未登录测试。

## 测试入口

- `ScanMindTests/CloudSync/CloudSyncServiceTests.swift`

## 当前验收口径

1. `CloudSyncAccountStatus.noAccount` 必须展示“未登录 iCloud”，并且 `canSync` 为 `false`。
2. 当用户已打开 iCloud 同步开关，但系统账号状态为未登录时，同步流程必须立即返回失败摘要和登录引导。
3. 未登录状态下不能继续读取本地待同步文档，也不能触发 CloudKit 远端查询或上传，避免无意义失败和误导性状态更新。

## 实现说明

- `CloudKitDocumentSyncService` 支持注入账号状态读取器，用于在单元测试中稳定模拟 `.noAccount`。
- 测试使用独立 `UserDefaults` suite 打开同步开关，避免污染真实用户设置。
- 测试仓储只记录是否读取本地文档，用来验证未登录时的前置拦截逻辑。

## 后续真机验收建议

- 在 iOS 真机退出 iCloud 后打开“我的 → iCloud 同步”，确认账号状态提示为“未登录 iCloud”。
- 尝试点击立即同步，确认不会上传文档，并展示登录 Apple ID 的引导文案。
- 登录 iCloud 后重新检查状态，确认同步入口可以恢复可用。
