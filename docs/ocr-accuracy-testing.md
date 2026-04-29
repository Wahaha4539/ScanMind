# ScanMind OCR 准确率测试说明

> 对应 `docs/TASKS.md` 的 L-02：OCR 准确率测试。

## 测试入口

- `ScanMindTests/OCR/OCRAccuracyTests.swift`
- `ScanMindTests/Quality/QualitySampleDocumentSetTests.swift`

## 当前验收口径

1. 使用 `QualitySampleDocumentSet.samples` 中的前 60 份质量样本文档作为 OCR 真值输入。
2. 通过 `OCRAccuracyScorer` 计算字符级准确率，评分前会忽略空白、常见标点和符号差异。
3. 对确定性模拟 OCR 输出要求：
   - 平均字符准确率 ≥ 96%
   - 单样本最低字符准确率 ≥ 90%
4. 在支持 Vision + UIKit 的平台上，额外生成一张高对比度英文图片并调用 `VisionOCRService` 做真实 OCR 冒烟测试，阈值为字符准确率 ≥ 70%。

## 为什么保留模拟 OCR 基线

当前开发环境是 Windows，无法运行 `xcodebuild`、iOS 模拟器或 Apple Vision。模拟 OCR 基线用于固定评分算法、样本真值和阈值，确保后续接入真实图片 fixture 时可以复用同一套指标。

## 后续增强

- 增加真实扫描图片/PDF fixture，并记录人工校对的 OCR 真值。
- 按分类、语言、页数维度输出准确率报告。
- 将 L-04 的 20 页 PDF 样本纳入同一评分器。
