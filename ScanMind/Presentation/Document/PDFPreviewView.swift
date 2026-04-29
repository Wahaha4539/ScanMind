import Foundation
import SwiftUI

#if canImport(PDFKit) && canImport(UIKit)
import PDFKit
#endif

#if canImport(UIKit)
import UIKit
#endif

/// PDF 预览页。
///
/// 使用 PDFKit 的 `PDFView` 包装成 SwiftUI 视图，供文档详情页预览本地 PDF 文件。
struct PDFPreviewView: View {
    let pdfURL: URL

    var body: some View {
#if canImport(PDFKit) && canImport(UIKit)
        if FileManager.default.fileExists(atPath: pdfURL.path) {
            PDFKitView(pdfURL: pdfURL)
                .ignoresSafeArea(edges: .bottom)
        } else {
            ContentUnavailableView(
                "PDF 文件不存在",
                systemImage: "doc.badge.questionmark",
                description: Text("本地文件可能已被移动或删除。")
            )
        }
#else
        ContentUnavailableView(
            "当前平台不支持 PDF 预览",
            systemImage: "doc.richtext",
            description: Text("PDFKit 预览仅在支持 UIKit 的平台可用。")
        )
#endif
    }
}

/// 系统分享面板。
///
/// 基于 `UIActivityViewController`，用于从文档详情页分享本地 PDF 文件。
struct PDFShareSheet: View {
    let pdfURL: URL

    var body: some View {
#if canImport(UIKit)
        ActivityViewController(activityItems: [pdfURL])
#else
        ContentUnavailableView(
            "当前平台不支持分享",
            systemImage: "square.and.arrow.up",
            description: Text("系统分享面板仅在支持 UIKit 的平台可用。")
        )
#endif
    }
}

#if canImport(PDFKit) && canImport(UIKit)
/// PDFKit 的 SwiftUI 桥接视图。
private struct PDFKitView: UIViewRepresentable {
    let pdfURL: URL

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = .systemGroupedBackground
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        guard context.coordinator.currentURL != pdfURL else { return }

        // 只在 URL 变化时重新加载 PDF，避免 SwiftUI 刷新导致阅读位置被重置。
        pdfView.document = PDFDocument(url: pdfURL)
        context.coordinator.currentURL = pdfURL
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var currentURL: URL?
    }
}
#endif

#if canImport(UIKit)
/// `UIActivityViewController` 的 SwiftUI 包装。
private struct ActivityViewController: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {
        // UIActivityViewController 无需响应 SwiftUI 状态刷新；保持空实现避免重复弹出分享面板。
    }
}
#endif