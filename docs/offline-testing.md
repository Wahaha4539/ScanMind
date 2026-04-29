# ScanMind 离线测试说明

> 对应 `docs/TASKS.md` 的 L-06：离线测试。

## 测试入口

- `ScanMindTests/Offline/OfflineModeTests.swift`

## 当前验收口径

1. 远程 AI 在网络不可用时必须回退本地分类结果。
2. 本地文档搜索不依赖网络，离线状态仍可按标题、OCR 文本和分类过滤。
3. L-01 的质量样本文档可以通过 `KeywordRuleClassifier` 在本地完成分类。

## 后续真机验收建议

- 在 iOS 真机开启飞行模式后，验证扫描、相册导入、PDF 导入、OCR、搜索和本地导出。
- 确认远程 AI 与 iCloud 同步失败时不会阻塞本地保存流程。
- 恢复网络后再验证 iCloud 同步状态是否可以继续重试。
