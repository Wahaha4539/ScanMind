# TestFlight 与反馈运营方案

> 覆盖 Epic M 的 M-09、M-10、M-11。当前环境无法访问 App Store Connect/TestFlight，因此本文件固化执行流程、招募结构和问题分级；真实邀请与反馈关闭需在 Apple Developer 账号中完成。

## M-09 TestFlight 内测（≥20 人）

### 内测目标

- 至少 20 名外部测试者，覆盖 iPhone 与 iPad、iCloud 已登录/未登录、免费用户/订阅沙盒用户。
- 每名测试者至少完成 5 份文档导入或扫描，其中至少 1 份多页 PDF。
- 内测周期建议 7 天，前 24 小时用于 Crash-free 与阻断问题观察。

### 测试者结构

| 人群               | 人数 | 重点验证                           |
| ------------------ | ---- | ---------------------------------- |
| 日常票据/发票用户  | 6    | 扫描、OCR、分类、金额/日期提取。   |
| 合同/办公文档用户  | 5    | 多页 PDF、搜索、分享、回收站。     |
| 多设备 iCloud 用户 | 4    | 同步状态、网络失败重试、冲突处理。 |
| 订阅沙盒用户       | 3    | 购买、恢复、过期、付费墙触发。     |
| 低端/旧设备用户    | 2    | 启动、内存、20 页 PDF 性能。       |

### TestFlight 邀请文案

欢迎参与 ScanMind 1.0 内测。请使用脱敏样本文档或非敏感资料验证扫描、OCR、分类、搜索、iCloud 同步和订阅流程。若遇到崩溃、卡死、保存失败或订阅异常，请通过 TestFlight 反馈并附上复现步骤、设备型号和 iOS 版本。

## M-10 收集反馈表

### 表单字段

| 字段                    | 类型   | 必填 | 说明                                                            |
| ----------------------- | ------ | ---- | --------------------------------------------------------------- |
| tester_id               | 文本   | 是   | TestFlight 昵称或内部编号。                                     |
| build_number            | 文本   | 是   | 例如 1.0 (1)。                                                  |
| device_model            | 文本   | 是   | 例如 iPhone 15 Pro、iPad Pro 12.9。                             |
| ios_version             | 文本   | 是   | 系统版本。                                                      |
| scenario                | 单选   | 是   | 扫描 / OCR / 分类 / 搜索 / iCloud / 订阅 / 隐私 / 性能 / 其他。 |
| severity                | 单选   | 是   | P0 / P1 / P2 / P3。                                             |
| summary                 | 文本   | 是   | 一句话概述问题或建议。                                          |
| steps_to_reproduce      | 长文本 | 否   | 复现步骤。                                                      |
| expected_result         | 长文本 | 否   | 期望结果。                                                      |
| actual_result           | 长文本 | 否   | 实际结果。                                                      |
| attachment              | 文件   | 否   | 截图、录屏或 TestFlight 诊断。                                  |
| contains_sensitive_data | 布尔   | 是   | 附件是否包含敏感内容，便于处理与脱敏。                          |

### CSV 表头模板

模板文件：`docs/testflight-feedback-template.csv`

```csv
tester_id,build_number,device_model,ios_version,scenario,severity,summary,steps_to_reproduce,expected_result,actual_result,attachment,contains_sensitive_data
```

## M-11 修复 P0/P1 问题

### 严重级别定义

| 级别 | 定义                                                   | 发布策略                           |
| ---- | ------------------------------------------------------ | ---------------------------------- |
| P0   | 崩溃、数据丢失、无法启动、订阅错误收费或隐私泄露风险。 | 阻断发布，必须修复并回归。         |
| P1   | 扫描/保存/OCR/搜索/同步主链路大面积不可用。            | 阻断发布，必须修复或降级关闭。     |
| P2   | 局部功能异常但有可接受绕过路径。                       | 可进入候选版本，但需记录修复计划。 |
| P3   | 文案、布局、轻微体验问题。                             | 不阻断 1.0，可排入 1.1。           |

### 当前状态

- 仓库内已完成 Epic L 的回归、Crash-free、启动性能和内存检查文档门禁。
- 当前没有来自 TestFlight 的真实 P0/P1 列表；真实内测开始后，本节应替换为问题编号、修复 PR/commit、回归结论和负责人。
- 若出现 P0/P1，必须更新 `docs/regression-test-checklist.md`，把对应复现路径加入发布前回归。
