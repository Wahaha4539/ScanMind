# App Review Notes：ScanMind 订阅与隐私说明

## 订阅商品

- 订阅组：ScanMind Pro
- 月订阅 Product ID：`com.example.scanmind.pro.monthly`
- 年订阅 Product ID：`com.example.scanmind.pro.yearly`
- 本地 StoreKit 配置：`ScanMind/ScanMind.storekit`

## Pro 权益

ScanMind Pro 解锁以下能力：

1. 无限扫描/导入与 OCR，不再受免费版每月 20 次限制。
2. iCloud 多设备同步，使用用户私有 CloudKit 数据库同步元数据、OCR 文本、PDF 和缩略图。
3. 批量导出 PDF（MVP 已完成付费墙触发入口，批量导出执行能力将在后续 Epic 中扩展）。
4. 完整 OCR 全文搜索与智能分类体验。

免费版支持本地保存、文档库、搜索、回收站和每月 20 次扫描/OCR。订阅过期后会自动回到免费权益，已有本地文档不会被删除。

## 审核测试路径

1. 打开 App，进入底部 Tab「我的」。
2. 点击「Pro 订阅」查看付费墙、月订阅、年订阅、权益说明和「恢复购买」。
3. 在「我的」中点击「iCloud 同步」；未订阅时会展示 iCloud 同步触发的付费墙。
4. 使用本地 StoreKit Configuration 或 Sandbox 账号购买 `ScanMind Pro Monthly/Yearly`。
5. 购买成功后「Pro 已解锁」，再次点击 iCloud 同步可进入同步页面。
6. 点击「恢复购买」可触发 StoreKit restore 流程；无有效订阅时会显示明确提示。

## 隐私与数据处理

- OCR 默认在设备本地通过 Apple Vision 执行。
- 远程 AI 分类默认关闭；开启后也只会发送脱敏后的 OCR 文本片段。
- iCloud 同步默认关闭，开启后数据保存在用户私有 CloudKit 数据库。
- App 不会把 OCR 全文写入日志；调试摘要只记录计数和非敏感状态。
- App 内「我的」→「隐私与数据」提供隐私说明、远程 AI/iCloud 开关、本地导出、删除本地数据、云端删除说明和 Face ID/设备锁。
- App Privacy 填写清单见 `docs/app-privacy-checklist.md`，隐私政策网页源文件见 `docs/privacy-policy.html`。
- MVP 未集成第三方分析、广告或崩溃采集 SDK；第三方 SDK 隐私审查见 `docs/third-party-sdk-privacy-review.md`。

## 外部配置待办

App Store Connect 中需要创建与本文件一致的订阅组和两个自动续订商品。当前仓库已包含本地 StoreKit 配置和审核说明；真实价格、销售地区、税务与沙盒测试账号需在提交审核前由 Apple Developer 账号完成配置。
