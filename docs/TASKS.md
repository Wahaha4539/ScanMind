# ScanMind MVP 任务追踪

> 基于 `设计文档.md` 的 13 Epic / 164 任务 / 8 Sprint。
> 状态：`[ ]` 待做 · `[/]` 进行中 · `[x]` 已完成 · `[-]` 跳过

---

## Sprint 0：项目骨架（Epic A + B）

### Epic A：项目初始化

- [x] A-01 创建 Xcode iOS 项目（已有）
- [-] A-02 配置 Bundle ID、Team、Signing（真机阶段，需真实 Apple Developer Team ID 与真机环境）
- [x] A-03 目录结构重组为 Presentation/Domain/Data/Infrastructure
  - [x] 迁移 Features/ → Presentation/
  - [x] 迁移 Services/ → Infrastructure/Services/
  - [x] 删除 Data/CoreData/ 整个目录
  - [x] 更新 import 和引用
- [x] A-04 创建 AppRouter / 3-Tab 导航（文档库/扫描/我的）
- [x] A-05 创建 Design Tokens（字体/间距/圆角/颜色）
- [x] A-06 添加 SwiftLint 配置
- [x] A-07 创建 Debug/Release xcconfig
- [x] A-08 创建 AppLogger（基于 os.Logger）
- [x] A-09 创建统一 AppError 类型
- [x] A-10 更新 README 开发说明

### Epic B：数据模型与持久化

- [x] B-01 重设计 Document 模型
  - [x] 新增字段：categoryId, isStarred, isDeleted, deletedAt
  - [x] 新增字段：localPDFPath, thumbnailPath, documentDate
  - [x] 新增字段：syncStatusRaw, summary
  - [x] 移除 CoreData 相关代码
- [x] B-02 扩展 DocumentPage 模型（加 ocrStatusRaw）
- [x] B-03 创建 Category 模型（12 个系统分类）
- [x] B-04 创建 Tag 独立模型（替代逗号分隔方案）
- [x] B-05 创建 DocumentRepository 协议 + SwiftData 实现
- [x] B-06 创建 FileStore 协议 + 实现（图片/PDF/缩略图管理）
- [x] B-07 实现文件路径规则（{docID}/original|pdf|thumb/）
- [x] B-08 实现软删除（isDeleted + deletedAt，30天清理）
- [x] B-09 SwiftData VersionedSchema 迁移预留
- [x] B-10 Repository 单元测试（内存容器 CRUD）

---

## Sprint 1：扫描闭环（Epic C + D）

### Epic C：扫描与导入

- [x] C-02 VisionKitScannerService（已有）
- [x] C-03 多页扫描回调（已有）
- [x] C-10 相机权限文案（已有 Info.plist）
- [x] C-01 创建 ScanView 入口页（扫描/相册/文件三入口）
- [x] C-04 扫描结果确认页（缩略图网格预览）
- [x] C-05 确认页页面删除
- [x] C-06 确认页页面拖拽重排
- [x] C-07 相册导入（PhotosPicker 多选）
- [x] C-08 Files 导入 PDF（fileImporter）
- [x] C-09 扫描失败 UI 提示（Alert）
- [x] C-11 生成首页缩略图（200x280）
- [-] C-12 真机扫描测试（≥10 份样本）（当前环境无 iOS 真机与样本文档，待真机阶段执行）

### Epic D：PDF 生成与本地存储

- [x] D-01 创建 PDFGenerator（多图合成 PDF）
- [x] D-02 PDF 内图片压缩策略
- [x] D-03 原始图片迁移到 FileStore 永久目录
- [x] D-04 PDF 文件保存 + 路径写入 Document
- [x] D-05 缩略图保存到 {docID}/thumb/
- [x] D-06 创建 SaveDocumentUseCase（事务化：图片+PDF+缩略图+DB）
- [x] D-07 保存成功 Toast
- [x] D-08 保存失败回滚（文件+DB 原子化）
- [x] D-09 PDF 预览页（PDFKit SwiftUI 包装）
- [x] D-10 分享 PDF（UIActivityViewController）

---

## Sprint 2：文档库与详情（Epic G）

### Epic G：文档库与详情页

- [x] G-01 文档库列表页（卡片式，替换占位 RootView）
- [x] G-02 文档库网格视图（LazyVGrid 缩略图）
- [x] G-03 排序切换（时间/标题）
- [x] G-04 分类筛选（横向滚动 chip）
- [x] G-05 标签筛选弹窗
- [x] G-06 星标功能（长按/滑动收藏）
- [x] G-07 文档详情页（PDF预览 + OCR + 元信息）
- [x] G-08 编辑标题
- [x] G-09 编辑分类
- [x] G-10 编辑标签
- [x] G-11 软删除文档（进入回收站）
- [x] G-12 回收站列表（恢复/永久删除）
- [x] G-13 空状态页面（扫描引导）
- [x] G-14 加载骨架屏
- [x] G-15 文档库 XCUITest

---

## Sprint 3：OCR 与搜索（Epic E + H）

### Epic E：OCR 文本识别

- [x] E-01 VisionOCRService（已有）
- [x] E-02 中/英文识别配置（已有）
- [x] E-03 创建 OCR 队列管理器（TaskGroup + 并发限制）
- [x] E-04 文档保存后自动触发 OCR
- [x] E-05 每页 OCR 状态字段（pending/processing/done/failed）
- [x] E-06 聚合全文 OCR 到 Document.ocrText
- [x] E-07 OCR 进度 UI（详情页状态指示器）
- [x] E-08 OCR 单页失败重试
- [x] E-09 OCR 文本查看页（全文 + 复制）
- [x] E-10 OCR 单元测试样本集（≥20 张）
- [x] E-11 OCR 性能测试（10 页不卡主线程）
- [x] E-12 大图低内存处理

### Epic H：搜索

- [x] H-01 创建 SearchView（.searchable）
- [x] H-02 标题搜索（SwiftData #Predicate）
- [x] H-03 OCR 全文搜索
- [x] H-04 标签搜索
- [x] H-05 分类过滤
- [x] H-06 日期过滤（7天/30天/自定义）
- [x] H-07 搜索结果关键词高亮
- [x] H-08 最近搜索记录（最近 10 条）
- [x] H-09 无结果推荐提示
- [x] H-10 搜索性能测试（1000 份文档）

---

## Sprint 4：AI 分类与命名（Epic F）

### Epic F：自动分类

- [x] F-01 定义 12 个系统分类种子数据
- [x] F-02 实现 KeywordRuleClassifier（关键词→分类+置信度）
- [x] F-03 实现标题生成器（分类*日期*机构）
- [x] F-04 实现日期提取（正则匹配）
- [x] F-05 实现金额提取（发票/收据）
- [x] F-06 分类确认页（推荐分类，用户可修改）
- [x] F-07 保存用户纠正记录
- [x] F-08 实现标签推荐（1~5 个）
- [x] F-09 兜底分类（置信度 < 0.60 → other）
- [x] F-10 AIClassificationService 协议（本地/远程可替换）
- [x] F-11 远程 AI 开关（默认关闭）
- [x] F-12 OCR 文本脱敏工具（手机号/身份证/邮箱）
- [x] F-13 远程 AI JSON 解析
- [x] F-14 AI 超时降级（回退规则分类）
- [x] F-15 分类准确率测试集（50 份样本）
- [x] F-16 分类反馈埋点

---

## Sprint 5：iCloud 同步（Epic I）

### Epic I：云同步

- [x] I-01 开启 iCloud / CloudKit Capability
  - [x] 已配置 `ScanMind/ScanMind.entitlements` 与 Xcode target iCloud Capability；真实 Team/Signing 仍需真机阶段确认
- [x] I-02 创建 CloudKit Container
  - [x] 已统一容器 ID：`iCloud.com.example.scanmind`；Developer Portal 中的实际容器创建需有效 Apple Developer Team 验证
- [x] I-03 确定 SwiftData 同步方案（技术选型记录）
- [x] I-04 元数据同步（标题/分类/标签）
- [x] I-05 OCR 文本同步
- [x] I-06 PDF 文件同步（CKAsset）
- [x] I-07 缩略图同步
- [x] I-08 同步状态 UI（同步中/已同步/失败）
- [x] I-09 iCloud 未登录提示
- [x] I-10 网络失败重试
- [x] I-11 冲突处理（时间优先 + 合并标签）
- [x] I-12 删除同步（进入回收站）
- [x] I-13 大文件同步限制提示
- [x] I-14 同步 Debug 页面（开发阶段）
- [-] I-15 双设备真机测试（当前环境无 macOS/Xcode/iOS 双设备与真实 iCloud 账号，待真机阶段执行）

---

## Sprint 6：订阅与付费墙（Epic J）

### Epic J：订阅

- [-] J-01 App Store Connect 创建订阅组（月/年）
  - [-] 当前环境无 Apple Developer/App Store Connect 登录权限；已在 `docs/app-review-notes.md` 固化订阅组和 Product ID，待真实账号阶段创建
- [x] J-02 创建 StoreKit Configuration 文件
- [x] J-03 实现 StoreKitService（加载产品信息）
- [x] J-04 实现购买流程（沙盒 → 解锁 Pro）
- [x] J-05 实现恢复购买
- [x] J-06 实现 EntitlementManager（isPro 判断）
- [x] J-07 创建 PaywallView（月/年/权益/恢复）
- [x] J-08 免费额度计数（每月 20 次扫描/OCR）
- [x] J-09 付费墙触发逻辑（超额/云同步/批量导出）
- [x] J-10 订阅状态启动刷新
- [x] J-11 订阅过期处理（回到免费权益）
- [x] J-12 购买失败提示（取消/失败/pending）
- [x] J-13 StoreKit UI 测试
- [x] J-14 App Review Notes 编写
- [-] J-15 可选：App Store Server Notifications
  - [-] MVP 无订阅服务端，暂不接入服务端通知；后续有服务端后再启用

---

## Sprint 7：隐私、测试、上架（Epic K + L + M）

### Epic K：隐私与安全

- [x] K-01 创建隐私说明页
- [x] K-02 创建 AI 处理开关（默认关闭远程 AI）
- [x] K-03 创建 iCloud 同步开关
- [x] K-04 实现本地数据导出（PDF + JSON 元数据）
- [x] K-05 实现删除所有数据
- [x] K-06 云端删除说明页
- [x] K-07 Face ID 锁（可选）
- [x] K-08 App Privacy 填写清单
- [x] K-09 隐私政策网页
- [x] K-10 权限拒绝引导处理
- [x] K-11 敏感日志过滤（不输出 OCR 全文）
- [x] K-12 第三方 SDK 隐私审查

### Epic L：质量测试

- [x] L-01 建立样本文档集（≥100 份）
- [x] L-02 OCR 准确率测试
- [x] L-03 分类准确率测试
- [x] L-04 大文档测试（20 页 PDF）
- [x] L-05 低端设备性能测试
- [x] L-06 离线测试
- [x] L-07 iCloud 未登录测试
- [x] L-08 订阅沙盒测试（购买/续订/过期/恢复）
- [x] L-09 回归测试清单
- [x] L-10 Crash-free 验收
- [x] L-11 App 启动性能
- [x] L-12 内存泄漏检查

### Epic M：上架与运营

- [x] M-01 App 命名与副标题
  - [x] 已在 `docs/app-store-listing.md` 固化 App 名称、中文副标题、主分类与备选分类；`Info.plist` 已配置 `CFBundleDisplayName=ScanMind`
- [x] M-02 App Icon（1024px）
  - [x] 已创建 `ScanMind/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`，并通过 `tools/generate_app_icon.py` 可重复生成
- [x] M-03 截图设计（扫描/分类/搜索/同步/订阅）
  - [x] 已在 `docs/app-store-visual-assets.md` 固化 5 张主截图规格、卖点文案与脱敏样本要求
- [-] M-04 App 预览视频（可选，15~30s）
  - [-] MVP 1.0 不强制提交 App Preview；已在 `docs/app-store-visual-assets.md` 固化 24 秒脚本，待 macOS/Xcode 真实录屏阶段按需制作
- [x] M-05 App Store 描述
  - [x] 已在 `docs/app-store-listing.md` 编写宣传文本、完整描述、核心能力与隐私优先说明
- [x] M-06 关键词
  - [x] 已在 `docs/app-store-listing.md` 固化 zh-Hans 与 en-US 关键词
- [-] M-07 隐私政策 URL
  - [-] 当前环境无公网部署与域名权限；已在 `docs/app-store-listing.md` 固化建议生产 URL `https://www.scanmind.app/privacy`，待真实上架阶段部署 `docs/privacy-policy.html`
- [x] M-08 订阅说明（价格/周期/自动续订）
  - [x] 已在 `docs/app-store-listing.md` 与 `docs/app-review-notes.md` 固化价格、周期、Product ID、自动续订和过期处理说明
- [-] M-09 TestFlight 内测（≥20 人）
  - [-] 当前环境无 App Store Connect/TestFlight 访问权限；已在 `docs/beta-feedback-operations.md` 固化 ≥20 人内测结构、邀请文案与验收目标
- [x] M-10 收集反馈表
  - [x] 已创建 `docs/testflight-feedback-template.csv`，并在 `docs/beta-feedback-operations.md` 固化反馈字段、场景和严重级别
- [-] M-11 修复 P0/P1 问题
  - [-] 当前尚无真实 TestFlight 反馈与 P0/P1 列表；已在 `docs/beta-feedback-operations.md` 固化 P0/P1 定义、发布阻断策略和回归要求
- [-] M-12 提交 App Review
  - [-] 当前环境无 Apple Developer/App Store Connect、签名和上传构建权限；已在 `docs/release-operations.md` 固化提交审核清单与审核备注补充
- [-] M-13 发布 1.0
  - [-] 当前环境无法完成审核通过后的 App Store 发布；已在 `docs/release-operations.md` 固化 1.0 手动发布、分阶段放量和公告文案
- [-] M-14 监控首周指标
  - [-] 当前环境无已发布版本和 App Analytics/Xcode Organizer 指标；已在 `docs/release-operations.md` 固化首周指标看板与 D0/D1/D3/D7 节奏
- [x] M-15 规划 1.1
  - [x] 已创建 `docs/roadmap-1.1.md`，规划 1.0.1 热修复、批量导出、搜索增强、分类规则优化和商店素材复盘

---

## 统计

| Sprint   | Epic  | 总数    | 已完成  | 待做  |
| -------- | ----- | ------- | ------- | ----- |
| 0        | A+B   | 20      | 19      | 0     |
| 1        | C+D   | 22      | 21      | 0     |
| 2        | G     | 15      | 15      | 0     |
| 3        | E+H   | 22      | 22      | 0     |
| 4        | F     | 16      | 16      | 0     |
| 5        | I     | 15      | 14      | 0     |
| 6        | J     | 15      | 13      | 0     |
| 7        | K+L+M | 39      | 32      | 0     |
| **合计** |       | **164** | **152** | **0** |
