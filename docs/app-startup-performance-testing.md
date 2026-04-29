# ScanMind App 启动性能测试说明

> 对应 `docs/TASKS.md` 的 L-11：App 启动性能。

## 自动化入口

- `ScanMindUITests/AppLaunchPerformanceUITests.swift`

## 当前验收口径

1. 使用 `XCTApplicationLaunchMetric` 记录冷启动指标。
2. UI 测试启动参数使用 `-ui-testing`，让 SwiftData 使用内存库，避免本机历史数据影响结果。
3. 首屏应直接进入三 Tab 框架，文档库空状态不应阻塞启动。

## 建议阈值

- iPhone 15 或同级模拟器：冷启动到首屏 P50 < 1.5 秒。
- 低端真机（iPhone XS / iPhone 11）：冷启动到首屏 P50 < 2.5 秒。
- 任一设备 P95 > 4 秒时，需要拆分启动性能优化任务。

## 手动复核

- [ ] 冷启动：杀死 App 后启动，确认首屏可交互。
- [ ] 热启动：后台切回前台，确认不重复执行昂贵初始化。
- [ ] 首屏：系统分类种子、订阅刷新和 iCloud 状态检查不得阻塞文档库展示。
