# ScanMind 内存泄漏检查说明

> 对应 `docs/TASKS.md` 的 L-12：内存泄漏检查。

## 自动化入口

- `ScanMindTests/Quality/MemoryLeakSmokeTests.swift`

## Instruments 检查流程

1. 使用 Leaks 模板运行 App，覆盖扫描、相册导入、20 页 PDF 生成、OCR、搜索、iCloud 同步页、订阅付费墙和隐私设置页。
2. 使用 Allocations 模板记录同一流程的峰值内存和对象增长趋势。
3. 对 20 页 PDF、OCR 队列和缩略图生成重复执行 3 次，确认内存可回落。
4. 进入 iCloud 同步和订阅页面后返回，确认服务对象、Task 和闭包没有持续增长。

## 验收标准

- Leaks 无持续增长的强引用环。
- Allocations 中重复操作后常驻内存不持续上升。
- 20 页 PDF 生成后临时图片/PDF 能清理。
- OCR 和 iCloud 失败重试不会留下无限生命周期 Task。

## 当前环境说明

当前 Windows 环境无法运行 Instruments；仓库内的冒烟测试仅验证关键管理对象可释放，真实泄漏分析需在 macOS 真机或模拟器阶段执行。
