# App Review、1.0 发布与首周监控方案

> 覆盖 Epic M 的 M-12、M-13、M-14。当前环境无法登录 App Store Connect、提交审核或查看 Xcode Organizer 指标，因此本文件作为真实发布阶段的操作清单。

## M-12 提交 App Review

### 提交前检查

- [ ] Bundle ID、Team、Signing 与 iCloud Container 使用真实 Apple Developer 账号配置。
- [ ] App Store Connect 已创建 ScanMind Pro 订阅组、月订阅和年订阅，并与 `ScanMind/ScanMind.storekit` 的 Product ID 一致。
- [ ] 隐私政策已部署到公开 HTTPS URL，并填入 App Store Connect。
- [ ] 上传 1.0 (1) 或更高构建，确认没有缺失 App Icon、截图、出口合规、年龄分级和隐私问卷。
- [ ] 审核备注使用 `docs/app-review-notes.md`，包含订阅测试路径、iCloud/AI 默认关闭说明和隐私处理说明。
- [ ] TestFlight ≥20 人完成至少 24 小时验证，P0/P1 均已关闭或确认不存在。

### 审核备注补充

审核员可在「我的」Tab 进入「Pro 订阅」「iCloud 同步」「隐私与数据」页面；OCR 默认本地执行，远程 AI 与 iCloud 均默认关闭。

## M-13 发布 1.0

### 发布策略

1. 审核通过后先选择手动发布，确认 App Store 页面、截图、隐私政策和订阅价格无误。
2. 首日建议 10% 分阶段发布；若 24 小时内 Crash-free sessions ≥ 99.5% 且无 P0/P1，逐步扩大到 50% 和 100%。
3. 若出现 P0/P1，暂停分阶段发布，保留当前版本并准备 1.0.1 热修复。

### 发布公告短文案

ScanMind 1.0 已发布：支持文档扫描、PDF 保存、本地 OCR、智能分类、全文搜索、回收站、隐私数据管理和可选 iCloud 同步。欢迎通过 App Store 评分或反馈表告诉我们你的使用体验。

## M-14 监控首周指标

### 首周指标看板

| 指标                | 目标/阈值    | 数据来源                            | 处理动作                                   |
| ------------------- | ------------ | ----------------------------------- | ------------------------------------------ |
| Crash-free sessions | ≥99.5%       | Xcode Organizer / App Store Connect | 低于阈值暂停放量，定位崩溃栈。             |
| 冷启动首屏          | P95 ≤ 2.0s   | Xcode Organizer / 本地性能测试      | 超阈值排查 SwiftData 初始化和首屏查询。    |
| 扫描/导入成功率     | ≥98%         | TestFlight 反馈 + 手工抽样          | 失败集中在权限、文件格式或内存时优先修复。 |
| OCR 完成率          | ≥95%         | 本地日志摘要 + 反馈                 | 大图失败时复核低内存处理。                 |
| iCloud 同步失败率   | ≤3%          | CloudSync Debug 页面 + 反馈         | 区分未登录、网络失败和 CloudKit 错误。     |
| 订阅购买/恢复异常   | 0 个 P0/P1   | StoreKit 沙盒 + 用户反馈            | 任何错误收费或权益异常阻断放量。           |
| App Store 转化率    | 建立首周基线 | App Analytics                       | 用于 1.1 截图/关键词优化。                 |

### 首周节奏

- D0：审核通过后手动发布，验证商店页和订阅商品可见。
- D1：检查 Crash-free、购买恢复、扫描保存链路，决定是否扩大分阶段发布。
- D3：汇总反馈表与 App Store 评价，确认 1.0.1 是否必要。
- D7：沉淀首周复盘，输入 `docs/roadmap-1.1.md`。
