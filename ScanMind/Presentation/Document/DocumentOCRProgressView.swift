import SwiftData
import SwiftUI

/// 文档详情页中的 OCR 进度区域。
///
/// 该视图读取 `ScanDocument.pages` 展示进度，并提供失败页重试入口；自动 OCR 首次触发由保存用例负责。
struct DocumentOCRProgressSection: View {
    @Environment(\.appDependencies) private var dependencies
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var entitlementManager: EntitlementManager

    let document: ScanDocument
    @State private var retryingPageIDs: Set<UUID> = []
    @State private var retryErrorMessage = ""
    @State private var isRetryErrorPresented = false
    @State private var paywallReason: PaywallTriggerReason?

    /// 创建 OCR 进度区域。
    ///
    /// - Parameter document: 需要展示 OCR 状态和执行失败重试的文档对象。
    init(document: ScanDocument) {
        self.document = document
    }

    var body: some View {
        Section("OCR 状态") {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.small) {
                Image(systemName: progress.systemImage)
                    .font(.headline)
                    .foregroundStyle(progress.tint)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xSmall) {
                    Text(progress.title)
                        .font(DesignTokens.FontToken.headline)
                        .foregroundStyle(DesignTokens.ColorToken.primaryText)

                    ProgressView(value: progress.completedPageCount, total: progress.totalPageCount)
                        .tint(progress.tint)

                    Text(progress.detail)
                        .font(DesignTokens.FontToken.caption)
                        .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                }
            }
            .padding(.vertical, DesignTokens.Spacing.xxSmall)
            .accessibilityElement(children: .combine)

            ForEach(failedPages) { page in
                HStack(spacing: DesignTokens.Spacing.small) {
                    Label("第 \(page.pageIndex + 1) 页识别失败", systemImage: "exclamationmark.circle")
                        .font(DesignTokens.FontToken.caption)
                        .foregroundStyle(DesignTokens.ColorToken.secondaryText)

                    Spacer(minLength: DesignTokens.Spacing.small)

                    Button {
                        Task { await retryOCR(for: page) }
                    } label: {
                        if retryingPageIDs.contains(page.id) {
                            ProgressView()
                        } else {
                            Text("重试")
                        }
                    }
                    .disabled(retryingPageIDs.contains(page.id))
                    .accessibilityLabel("重试第 \(page.pageIndex + 1) 页 OCR")
                }
            }
        }
        .alert("OCR 重试失败", isPresented: $isRetryErrorPresented) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(retryErrorMessage)
        }
        .sheet(item: $paywallReason) { reason in
            NavigationStack {
                PaywallView(reason: reason)
            }
        }
    }

    private var progress: DocumentOCRProgress {
        DocumentOCRProgress(pages: document.pages)
    }

    private var failedPages: [ScanPage] {
        document.pages
            .filter { $0.ocrStatus == .failed }
            .sorted { $0.pageIndex < $1.pageIndex }
    }

    /// 重试单个失败页面的 OCR。
    ///
    /// 副作用：将页面状态切换为识别中，调用 OCR 服务，成功后写回文本块并保存 SwiftData；失败时恢复 failed 状态。
    @MainActor
    private func retryOCR(for page: ScanPage) async {
        guard !retryingPageIDs.contains(page.id) else { return }
        guard entitlementManager.canUse(.ocr) else {
            paywallReason = .ocrQuotaExceeded
            return
        }
        guard let imageURL = page.processedImageURL ?? page.imageURL else {
            presentRetryError("第 \(page.pageIndex + 1) 页图片地址无效，无法重试。")
            return
        }

        retryingPageIDs.insert(page.id)
        defer { retryingPageIDs.remove(page.id) }

        page.ocrStatus = .processing
        document.status = .recognizing
        document.touch()

        do {
            try modelContext.save()
            let inputPage = OCRInputPage(id: page.id, imageURL: imageURL, pageIndex: page.pageIndex)
            let result = try await dependencies.makeOCRService().recognizeText(in: inputPage, configuration: .init())
            page.applyOCRResult(result)
            try modelContext.save()
            entitlementManager.consumeFreeUsage([.ocr])
        } catch {
            // 重试失败只影响当前页，保留失败状态供用户稍后再次点击重试。
            page.ocrStatus = .failed
            document.status = .failed
            document.touch()
            try? modelContext.save()
            presentRetryError(AppLogSanitizer.redacted(error.localizedDescription))
        }
    }

    /// 展示单页 OCR 重试错误。
    private func presentRetryError(_ message: String) {
        retryErrorMessage = message
        isRetryErrorPresented = true
    }
}

/// OCR 页面状态聚合结果。
///
/// 把 UI 文案和计数集中在值类型中，避免详情页直接散落多处状态判断。
private struct DocumentOCRProgress {
    let pageCount: Int
    let totalPageCount: Double
    let completedPageCount: Double
    let pendingCount: Int
    let processingCount: Int
    let failedCount: Int

    init(pages: [ScanPage]) {
        let statuses = pages.map(\.ocrStatus)
        pageCount = statuses.count
        totalPageCount = Double(max(pageCount, 1))
        completedPageCount = Double(statuses.filter { $0 == .done }.count)
        pendingCount = statuses.filter { $0 == .pending }.count
        processingCount = statuses.filter { $0 == .processing }.count
        failedCount = statuses.filter { $0 == .failed }.count
    }

    var title: String {
        if pageCount == 0 {
            return "暂无可识别页面"
        }

        if failedCount > 0 {
            return "部分页面识别失败"
        }

        if processingCount > 0 {
            return "正在识别文本"
        }

        if completedPageCount == totalPageCount {
            return "OCR 已完成"
        }

        return pendingCount > 0 ? "等待自动识别" : "OCR 状态未知"
    }

    var detail: String {
        guard pageCount > 0 else {
            return "该文档没有可执行 OCR 的图片页面。"
        }

        let parts = [
            "已识别 \(Int(completedPageCount))/\(pageCount) 页",
            "识别中 \(processingCount)",
            "待识别 \(pendingCount)",
            "失败 \(failedCount)"
        ]
        return parts.joined(separator: " · ")
    }

    var systemImage: String {
        if failedCount > 0 {
            return "exclamationmark.triangle.fill"
        }

        if processingCount > 0 {
            return "text.viewfinder"
        }

        if completedPageCount == totalPageCount {
            return "checkmark.circle.fill"
        }

        return "clock.fill"
    }

    var tint: Color {
        if failedCount > 0 {
            return .orange
        }

        if processingCount > 0 {
            return DesignTokens.ColorToken.accent
        }

        if completedPageCount == totalPageCount {
            return .green
        }

        return DesignTokens.ColorToken.secondaryText
    }
}