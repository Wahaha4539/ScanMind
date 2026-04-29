# ScanMind 大文档 PDF 测试说明

> 对应 `docs/TASKS.md` 的 L-04：大文档测试（20 页 PDF）。

## 测试入口

- `ScanMindTests/PDF/LargeDocumentPDFTests.swift`
- `ScanMindTests/Quality/QualitySampleDocumentSetTests.swift`

## 当前验收口径

1. 从 L-01 的质量样本文档集中选择 `pageCount == 20` 的大文档样本。
2. 在支持 UIKit 的测试环境中生成 20 张临时 JPEG 页面。
3. 使用 `PDFGenerator` 合成 PDF。
4. 校验生成的 PDF 数据非空，且体积低于 20 MB。
5. 在支持 PDFKit 的环境中重新打开 PDF，确认页数为 20 页。

## 环境说明

当前 Windows 环境无法执行 UIKit/PDFKit 路径，因此测试文件使用条件编译：Windows 侧保留样本选择和静态检查，真实 20 页 PDF 生成与页数读取需要在 macOS/Xcode 或 iOS 模拟器中执行。

## 后续增强

- 将真实 20 页合同/票据 PDF fixture 纳入回归集。
- 记录生成耗时、峰值内存和导出文件体积。
- 与 L-05 低端设备性能测试联动，设定设备侧耗时阈值。
