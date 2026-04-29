# ScanMind 订阅沙盒测试说明

> 对应 `docs/TASKS.md` 的 L-08：订阅沙盒测试（购买/续订/过期/恢复）。

## 自动化入口

- `ScanMindTests/Subscription/SubscriptionSandboxConfigurationTests.swift`
- `ScanMindUITests/SubscriptionPaywallUITests.swift`
- `ScanMind/ScanMind.storekit`

## 当前验收口径

1. `ScanMind.storekit` 必须包含月订阅 `com.example.scanmind.pro.monthly` 和年订阅 `com.example.scanmind.pro.yearly`。
2. 月订阅周期必须为 `P1M`，年订阅周期必须为 `P1Y`，用于覆盖沙盒续订/过期节奏。
3. 付费墙必须展示月/年订阅、恢复购买按钮，以及购买成功、取消、pending、失败等结果文案。
4. 共享 Scheme 必须引用本地 StoreKit Configuration，确保 Xcode 沙盒测试使用固定商品配置。

## 手动沙盒流程

1. 在 Xcode Scheme 中选择 `ScanMind.storekit`。
2. 打开“我的 → Pro 订阅”，验证月订阅和年订阅都可见。
3. 购买月订阅，确认 `EntitlementManager.isPro` 变为 `true`，付费墙展示 Pro 已解锁。
4. 在 StoreKit Transaction Manager 中触发续订，确认权益仍保持有效。
5. 在 StoreKit Transaction Manager 中让订阅过期，确认 App 刷新后回到免费权益。
6. 删除本地交易缓存后点击“恢复购买”，确认有效订阅可以恢复；无有效订阅时展示失败提示。

## 环境说明

当前 Windows 环境无法弹出 StoreKit 沙盒购买界面，因此自动化测试固定 StoreKit 配置和 UI 文案；真实购买、续订、过期和恢复需在 macOS/Xcode 或 TestFlight 沙盒账号中执行。
