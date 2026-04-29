# ScanMind 分类准确率测试说明

> 对应 `docs/TASKS.md` 的 L-03：分类准确率测试。

## 测试入口

- `ScanMindTests/Classification/ClassificationAccuracyTests.swift`
- `ScanMindTests/Quality/QualitySampleDocumentSetTests.swift`

## 当前验收口径

1. 使用 L-01 的 108 份质量样本文档作为分类真值集。
2. 使用 `KeywordRuleClassifier` 对每份样本的标题、OCR 文本、日期和来源进行本地分类。
3. 整体分类准确率要求 ≥ 95%。
4. 每个系统分类的分类准确率要求 ≥ 90%。
5. 分类结果必须保留可展示标题、1~5 个推荐标签、合法分类 ID 和非空原因。

## 设计说明

当前 MVP 的自动分类以本地关键词规则为主，测试优先验证规则不出现大面积回归。后续如果启用远程 AI，可在同一份样本集上增加远程分类准确率对比，但远程测试应默认关闭或使用固定 mock，避免 CI 依赖网络服务。

## 后续增强

- 输出分类混淆矩阵，定位易混淆分类。
- 引入真实扫描 OCR 文本，验证真实噪声下的分类准确率。
- 将用户纠正反馈样本纳入回归集。
