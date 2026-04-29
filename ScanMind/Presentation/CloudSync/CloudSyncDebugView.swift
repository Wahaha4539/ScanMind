import SwiftData
import SwiftUI

/// iCloud 同步调试页。
///
/// 开发阶段集中展示同步开关、账号状态、手动同步、失败重试和本地文档同步状态，便于真机验证 CloudKit 行为。
struct CloudSyncDebugView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(CloudSyncSettings.isEnabledKey) private var isCloudSyncEnabled = false
    @Query(sort: \ScanDocument.updatedAt, order: .reverse) private var documents: [ScanDocument]

    @State private var accountSnapshot = CloudSyncAccountSnapshot(
        status: .couldNotDetermine,
        message: "正在检查 iCloud 状态…"
    )
    @State private var lastSummary: CloudSyncSummary?
    @State private var isCheckingAccount = false
    @State private var isSyncing = false
    @State private var isServiceErrorPresented = false
    @State private var serviceErrorMessage = ""

    private var pendingOrFailedDocuments: [ScanDocument] {
        documents.filter { document in
            document.syncStatus == .pendingUpload || document.syncStatus == .failed || document.syncStatus == .syncing
        }
    }

    private var syncStatusCounts: [DocumentSyncStatus: Int] {
        documents.reduce(into: [:]) { counts, document in
            counts[document.syncStatus, default: 0] += 1
        }
    }

    var body: some View {
        List {
            Section("同步开关") {
                Toggle(isOn: $isCloudSyncEnabled) {
                    Label("iCloud 同步", systemImage: "icloud")
                }
                .onChange(of: isCloudSyncEnabled) { _, isEnabled in
                    guard isEnabled else { return }
                    Task { await refreshAccountStatus() }
                }
            } footer: {
                Text("开启后会把文档元数据、OCR 文本、PDF 和缩略图同步到用户私有 CloudKit 数据库。")
            }

            Section("账号状态") {
                Label(accountSnapshot.status.title, systemImage: accountSnapshot.status.systemImage)
                Text(accountSnapshot.message)
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(accountSnapshot.canSync ? DesignTokens.ColorToken.secondaryText : .red)

                Button {
                    Task { await refreshAccountStatus() }
                } label: {
                    Label(isCheckingAccount ? "检查中…" : "重新检查", systemImage: "arrow.clockwise")
                }
                .disabled(isCheckingAccount)
            }

            Section("同步操作") {
                Button {
                    Task { await performSync(isRetryOnly: false) }
                } label: {
                    Label(isSyncing ? "同步中…" : "立即同步全部文档", systemImage: "arrow.triangle.2.circlepath.icloud")
                }
                .disabled(!isCloudSyncEnabled || isSyncing)

                Button {
                    Task { await performSync(isRetryOnly: true) }
                } label: {
                    Label("重试失败/待上传", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                }
                .disabled(!isCloudSyncEnabled || isSyncing || pendingOrFailedDocuments.isEmpty)
            } footer: {
                Text("网络失败会按 CloudKit 建议和指数退避重试；超过大小限制的 PDF 会被跳过并标记为同步失败。")
            }

            localStatusSection
            lastSummarySection
            pendingDocumentsSection
            sizeLimitSection
        }
        .navigationTitle("iCloud 同步")
        .task {
            await refreshAccountStatus()
        }
        .alert("同步服务不可用", isPresented: $isServiceErrorPresented) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(serviceErrorMessage)
        }
    }

    private var localStatusSection: some View {
        Section("本地状态") {
            LabeledContent("文档总数", value: "\(documents.count)")
            ForEach(DocumentSyncStatus.allCases, id: \.self) { status in
                LabeledContent(status.title, value: "\(syncStatusCounts[status, default: 0])")
            }
        }
    }

    @ViewBuilder
    private var lastSummarySection: some View {
        if let lastSummary {
            Section("最近一次结果") {
                LabeledContent("耗时", value: lastSummary.durationText)
                LabeledContent("上传", value: "\(lastSummary.uploadedCount)")
                LabeledContent("下载", value: "\(lastSummary.downloadedCount)")
                LabeledContent("冲突", value: "\(lastSummary.conflictCount)")
                LabeledContent("失败", value: "\(lastSummary.failedCount)")
                LabeledContent("大文件跳过", value: "\(lastSummary.skippedLargeFileCount)")

                if !lastSummary.messages.isEmpty {
                    ForEach(lastSummary.messages, id: \.self) { message in
                        Text(message)
                            .font(DesignTokens.FontToken.caption)
                            .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var pendingDocumentsSection: some View {
        if !pendingOrFailedDocuments.isEmpty {
            Section("待处理文档") {
                ForEach(pendingOrFailedDocuments) { document in
                    HStack(spacing: DesignTokens.Spacing.small) {
                        Image(systemName: document.syncStatus.systemImage)
                            .foregroundStyle(document.syncStatus == .failed ? .red : DesignTokens.ColorToken.accent)

                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
                            Text(document.title)
                                .font(DesignTokens.FontToken.body)
                                .foregroundStyle(DesignTokens.ColorToken.primaryText)

                            Text(document.syncStatus.title)
                                .font(DesignTokens.FontToken.caption)
                                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                        }
                    }
                }
            }
        }
    }

    private var sizeLimitSection: some View {
        Section("大文件限制") {
            Text("单个 PDF 或缩略图超过 \(Self.formattedByteCount(CloudSyncSettings.maxAssetByteSize)) 时不会上传，请拆分文档或降低 PDF 体积后重试。")
                .font(DesignTokens.FontToken.caption)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
        }
    }

    /// 创建当前页面使用的同步服务。
    ///
    /// 这里按需构造轻量服务，避免在应用启动时就访问 CloudKit；本地文件目录不可用时会提示用户重试。
    private func makeCloudSyncService() throws -> any CloudSyncService {
        let repository = SwiftDataDocumentRepository(modelContext: modelContext)
        let fileStore = try LocalFileStore()
        return CloudKitDocumentSyncService(repository: repository, fileStore: fileStore)
    }

    private func refreshAccountStatus() async {
        isCheckingAccount = true
        defer { isCheckingAccount = false }

        do {
            let service = try makeCloudSyncService()
            accountSnapshot = await service.accountStatus()
        } catch {
            showServiceError(error)
        }
    }

    private func performSync(isRetryOnly: Bool) async {
        isSyncing = true
        defer { isSyncing = false }

        do {
            let service = try makeCloudSyncService()
            if isRetryOnly {
                lastSummary = await service.retryFailedDocuments()
            } else {
                lastSummary = await service.syncAllDocuments()
            }
            accountSnapshot = await service.accountStatus()
        } catch {
            showServiceError(error)
        }
    }

    private func showServiceError(_ error: Error) {
        serviceErrorMessage = "无法创建 iCloud 同步服务：\(AppLogSanitizer.redacted(error.localizedDescription))"
        isServiceErrorPresented = true
    }

    private static func formattedByteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}