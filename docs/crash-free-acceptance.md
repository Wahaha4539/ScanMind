# ScanMind Crash-free 验收说明

> 对应 `docs/TASKS.md` 的 L-10：Crash-free 验收。

## 验收指标

- Crash-free sessions ≥ 99.5%。
- Crash-free users ≥ 99.5%。
- 0 个 P0 崩溃，0 个阻塞扫描/保存/订阅的 P1 崩溃。
- 新版本 TestFlight 至少完成 24 小时小范围验证后再进入 App Review。

## 数据来源

1. Xcode Organizer：查看 TestFlight 和 App Store 版本的 Crashes、Energy、Launch、Memory 指标。
2. TestFlight 反馈：收集用户描述、设备型号、系统版本和复现步骤。
3. 本地符号化日志：确认崩溃栈不包含 OCR 全文、PDF 内容或其他敏感数据。

## 发布前检查

- [ ] 回归清单已执行，0 个 P0/P1 未关闭问题。
- [ ] Xcode Organizer 中最近构建无新增高频崩溃聚类。
- [ ] StoreKit、iCloud、OCR、PDF 生成和本地删除流程无阻塞崩溃。
- [ ] 如果 Crash-free sessions 低于 99.5%，必须延后发布并拆分修复任务。

## 当前环境说明

当前 Windows 环境无法访问 Xcode Organizer 或 TestFlight 崩溃数据，因此本仓库先固化验收阈值和检查流程；真实指标需在 macOS/Xcode/TestFlight 阶段填写。
