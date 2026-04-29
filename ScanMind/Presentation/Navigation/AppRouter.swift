import SwiftData
import SwiftUI

/// 应用主导航容器。
///
/// 负责组织 MVP 阶段的三段式底部导航：文档库、扫描、我的。当前只承载页面切换状态，
/// 不直接处理业务跳转，后续可在这里集中扩展文档详情、扫描确认页等路由入口。
struct AppRouter: View {
    @State private var selectedTab: AppTab = .library

    var body: some View {
        TabView(selection: $selectedTab) {
            RootView()
                .tabItem { Label(AppTab.library.title, systemImage: AppTab.library.systemImage) }
                .tag(AppTab.library)

            ScanView()
                .tabItem { Label(AppTab.scan.title, systemImage: AppTab.scan.systemImage) }
                .tag(AppTab.scan)

            ProfilePlaceholderView()
                .tabItem { Label(AppTab.profile.title, systemImage: AppTab.profile.systemImage) }
                .tag(AppTab.profile)
        }
    }
}

/// App 一级 Tab 定义。
///
/// 集中保存标题和系统图标，避免各页面分散硬编码 Tab 展示信息。
private enum AppTab: Hashable {
    case library
    case scan
    case profile

    var title: String {
        switch self {
        case .library:
            return "文档库"
        case .scan:
            return "扫描"
        case .profile:
            return "我的"
        }
    }

    var systemImage: String {
        switch self {
        case .library:
            return "doc.text"
        case .scan:
            return "camera.viewfinder"
        case .profile:
            return "person.crop.circle"
        }
    }
}

/// 我的页占位。
///
/// 当前用于固定三 Tab 信息架构，设置、订阅、隐私和回收站等能力会在后续 Epic 中逐步补齐。
private struct ProfilePlaceholderView: View {
    @EnvironmentObject private var entitlementManager: EntitlementManager

    var body: some View {
        NavigationStack {
            List {
                Section("账户与设置") {
                    NavigationLink {
                        PaywallView(reason: .manual)
                    } label: {
                        Label("Pro 订阅", systemImage: "crown")
                    }
                    cloudSyncEntry
                    NavigationLink {
                        PrivacySettingsView()
                    } label: {
                        Label("隐私与数据", systemImage: "hand.raised")
                    }
                } footer: {
                    Text("远程 AI、iCloud 同步和 Face ID 锁可在“隐私与数据”中管理，远程能力默认关闭。")
                }

                Section("文档管理") {
                    batchExportEntry
                    NavigationLink {
                        DocumentTrashView()
                    } label: {
                        Label("回收站", systemImage: "trash")
                    }
                }
            }
            .navigationTitle("我的")
        }
    }

    /// 批量导出是 Pro 权益：免费用户进入对应付费墙，Pro 用户看到后续实现占位说明。
    @ViewBuilder
    private var batchExportEntry: some View {
        if entitlementManager.isPro {
            NavigationLink {
                BatchExportPlaceholderView()
            } label: {
                Label("批量导出", systemImage: "square.and.arrow.up.on.square")
            }
        } else {
            NavigationLink {
                PaywallView(reason: .batchExport)
            } label: {
                Label("批量导出", systemImage: "square.and.arrow.up.on.square")
            }
        }
    }

    /// iCloud 同步是 Pro 权益：已订阅进入同步页，免费用户先看到对应付费墙。
    @ViewBuilder
    private var cloudSyncEntry: some View {
        if entitlementManager.isPro {
            NavigationLink {
                CloudSyncDebugView()
            } label: {
                Label("iCloud 同步", systemImage: "icloud")
            }
        } else {
            NavigationLink {
                PaywallView(reason: .cloudSync)
            } label: {
                Label("iCloud 同步", systemImage: "icloud")
            }
        }
    }
}

/// 批量导出占位页。
///
/// Epic J 只负责订阅触发与权益判断，真正的多文档 ZIP/PDF 导出会在后续批量操作任务中实现。
private struct BatchExportPlaceholderView: View {
    var body: some View {
        ContentUnavailableView(
            "批量导出即将开放",
            systemImage: "square.and.arrow.up.on.square",
            description: Text("Pro 权益已解锁；后续版本会在这里提供多份文档批量导出。")
        )
        .navigationTitle("批量导出")
    }
}

/// 文档回收站列表。
///
/// 展示已软删除文档，并提供恢复或永久删除入口。永久删除会移除数据库记录，并尽力清理本地文档文件目录。
private struct DocumentTrashView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ScanDocument.updatedAt, order: .reverse) private var documents: [ScanDocument]

    @State private var documentPendingPermanentDelete: ScanDocument?
    @State private var isRestoreErrorPresented = false
    @State private var restoreErrorMessage = ""
    @State private var isPermanentDeleteErrorPresented = false
    @State private var permanentDeleteErrorMessage = ""

    private let fileStore = try? LocalFileStore()

    private var deletedDocuments: [ScanDocument] {
        documents.filter(\.isDeleted).sorted { left, right in
            (left.deletedAt ?? left.updatedAt) > (right.deletedAt ?? right.updatedAt)
        }
    }

    private var isPermanentDeleteConfirmationPresented: Binding<Bool> {
        Binding(
            get: { documentPendingPermanentDelete != nil },
            set: { isPresented in
                if !isPresented {
                    documentPendingPermanentDelete = nil
                }
            }
        )
    }

    var body: some View {
        List {
            if deletedDocuments.isEmpty {
                ContentUnavailableView(
                    "回收站为空",
                    systemImage: "trash",
                    description: Text("删除的文档会在这里保留 30 天，可在清理前恢复。")
                )
            } else {
                Section("已删除文档") {
                    ForEach(deletedDocuments) { document in
                        DocumentTrashRow(document: document)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    restore(document)
                                } label: {
                                    Label("恢复", systemImage: "arrow.uturn.backward")
                                }
                                .tint(.green)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    documentPendingPermanentDelete = document
                                } label: {
                                    Label("永久删除", systemImage: "trash")
                                }
                            }
                    }
                } footer: {
                    Text("左滑可永久删除，右滑可恢复。永久删除后无法在本机找回。")
                }
            }
        }
        .navigationTitle("回收站")
        .confirmationDialog(
            "永久删除文档？",
            isPresented: isPermanentDeleteConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("永久删除", role: .destructive) {
                if let document = documentPendingPermanentDelete {
                    permanentlyDelete(document)
                }
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("该操作会删除数据库记录和本地文件，无法撤销。")
        }
        .alert("恢复失败", isPresented: $isRestoreErrorPresented) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(restoreErrorMessage)
        }
        .alert("永久删除失败", isPresented: $isPermanentDeleteErrorPresented) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(permanentDeleteErrorMessage)
        }
    }

    /// 恢复软删除文档到文档库。
    ///
    /// 保存失败时回滚删除状态，避免回收站和文档库同时显示异常。
    private func restore(_ document: ScanDocument) {
        let originalIsDeleted = document.isDeleted
        let originalDeletedAt = document.deletedAt
        let originalUpdatedAt = document.updatedAt
        let originalSyncStatus = document.syncStatus

        document.isDeleted = false
        document.deletedAt = nil
        document.touch()
        document.markNeedsCloudSync()

        do {
            try modelContext.save()
        } catch {
            document.isDeleted = originalIsDeleted
            document.deletedAt = originalDeletedAt
            document.updatedAt = originalUpdatedAt
            document.syncStatus = originalSyncStatus
            restoreErrorMessage = "无法恢复“\(document.title)”，请稍后重试。"
            isRestoreErrorPresented = true
        }
    }

    /// 永久删除文档记录，并清理本地文件目录。
    ///
    /// 文件清理失败会阻止数据库删除，避免记录消失后遗留无法定位的文档目录。
    private func permanentlyDelete(_ document: ScanDocument) {
        guard let fileStore else {
            permanentDeleteErrorMessage = "无法访问本地文件目录，请稍后重试。"
            isPermanentDeleteErrorPresented = true
            return
        }

        do {
            try fileStore.deleteDocumentDirectory(documentID: document.id)
            modelContext.delete(document)
            try modelContext.save()
            documentPendingPermanentDelete = nil
        } catch {
            permanentDeleteErrorMessage = "无法永久删除“\(document.title)”，请稍后重试。"
            isPermanentDeleteErrorPresented = true
        }
    }
}

/// 回收站文档行。
private struct DocumentTrashRow: View {
    let document: ScanDocument

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(document.title)
                    .font(DesignTokens.FontToken.body)
                    .foregroundStyle(DesignTokens.ColorToken.primaryText)

                Text(subtitle)
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(DesignTokens.ColorToken.secondaryText)
            }
        } icon: {
            Image(systemName: "doc.text")
                .foregroundStyle(DesignTokens.ColorToken.accent)
        }
    }

    private var subtitle: String {
        let deletedText = document.deletedAt?.formatted(date: .abbreviated, time: .shortened) ?? "未知时间"
        return "删除于 \(deletedText) · \(document.pageCount) 页"
    }
}