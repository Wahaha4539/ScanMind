# ScanMind 低端设备性能测试说明

> 对应 `docs/TASKS.md` 的 L-05：低端设备性能测试。

## 测试入口

- `ScanMindTests/Performance/LowEndDevicePerformanceTests.swift`

## 当前基线

当前环境无法连接真实低端 iPhone，因此先建立可重复的本地性能基线：

1. 1200 份文档搜索过滤耗时 < 0.50 秒。
2. 540 份质量样本分类批处理耗时 < 1.00 秒。
3. 108 份样本 OCR 字符准确率评分耗时 < 1.00 秒。

## 后续真机验收建议

- 选择最低支持系统附近的设备，例如 iPhone XS / iPhone 11 或同级旧机型。
- 使用 100+ 样本文档和 20 页 PDF 样本进行端到端操作。
- 记录冷启动、搜索、分类、OCR 队列和 PDF 生成耗时。
- 若真机结果显著慢于当前基线，应在 `docs/TASKS.md` 中拆分优化任务。
