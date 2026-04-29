import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// OCR 全文查看页。
///
/// 展示文档聚合后的 OCR 文本，并提供一键复制入口；该页面只读 `ScanDocument`，不修改数据库。
struct OCRTextDetailView: View {
    let document: ScanDocument
    @State private var isCopiedAlertPresented = false

    /// 创建 OCR 全文查看页。
    ///
    /// - Parameter document: 需要展示 OCR 聚合全文的文档对象。
    init(document: ScanDocument) {
        self.document = document
    }

    private var fullText: String {
        document.fullTextPreview
    }

    private var canCopy: Bool {
        !fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.medium) {
                if canCopy {
                    Text(fullText)
                        .font(DesignTokens.FontToken.body)
                        .foregroundStyle(DesignTokens.ColorToken.primaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ContentUnavailableView(
                        "暂无 OCR 文本",
                        systemImage: "text.viewfinder",
                        description: Text("文档识别完成后会在这里展示可复制的全文。")
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, DesignTokens.Spacing.large)
                }
            }
            .padding(DesignTokens.Spacing.medium)
        }
        .background(DesignTokens.ColorToken.pageBackground.ignoresSafeArea())
        .navigationTitle("OCR 全文")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: copyFullText) {
                    Label("复制", systemImage: "doc.on.doc")
                }
                .disabled(!canCopy)
            }
        }
        .alert("已复制", isPresented: $isCopiedAlertPresented) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text("OCR 全文已复制到剪贴板。")
        }
    }

    /// 复制 OCR 全文到系统剪贴板。
    ///
    /// 副作用：在 iOS 运行时写入 `UIPasteboard.general.string`；非 UIKit 平台只展示成功提示，避免编译失败。
    private func copyFullText() {
        guard canCopy else { return }

#if canImport(UIKit)
        UIPasteboard.general.string = fullText
#endif
        isCopiedAlertPresented = true
    }
}