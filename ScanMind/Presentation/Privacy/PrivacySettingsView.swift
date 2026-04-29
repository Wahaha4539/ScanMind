import Foundation
import SwiftData
import SwiftUI

#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

#if canImport(UIKit)
import UIKit
#endif

/// 隐私与安全设置使用的持久化 Key。
///
/// 统一维护 Key 可以避免多个页面硬编码字符串，后续迁移或清理用户本地数据时也能复用同一来源。
enum PrivacySettingsKeys {
    static let isAppLockEnabled = "appLockEnabled"
    static let recentSearches = "recentSearches"
    static let classificationFeedbackRecords = "classificationFeedbackRecords"
}

/// 隐私与数据管理页面。
///
/// 集中承载 Epic K 的用户可见能力：隐私说明、远程 AI/iCloud 开关、本地导出、删除所有数据、云端删除说明和 Face ID 锁。
struct PrivacySettingsView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \ScanDocument.updatedAt, order: .reverse) private var documents: [ScanDocument]
    @Query(sort: \DocumentTag.name, order: .forward) private var allTags: [DocumentTag]

    @AppStorage(RemoteAIClassificationSettings.isEnabledKey) private var isRemoteAIClassificationEnabled = false
    @AppStorage(CloudSyncSettings.isEnabledKey) private var isCloudSyncEnabled = false
    @AppStorage(PrivacySettingsKeys.isAppLockEnabled) private var isAppLockEnabled = false

    @State private var exportResult: DocumentDataExportResult?
    @State private var isExporting = false
    @State private var isDeleteConfirmationPresented = false
    @State private var alertMessage: PrivacySettingsAlert?

    private let fileStore = try? LocalFileStore()

    var body: some View {
        List {
            Section("隐私说明") {
                NavigationLink {
                    PrivacyNoticeView()
                } label: {
                    Label("ScanMind 如何处理数据", systemImage: "hand.raised")
                }

                NavigationLink {
                    CloudDeletionGuideView()
                } label: {
                    Label("云端删除说明", systemImage: "icloud.slash")
                }

                NavigationLink {
                    PrivacyPolicyView()
                } label: {
                    Label("隐私政策", systemImage: "doc.text.magnifyingglass")
                }
            }

            Section("数据处理开关") {
                Toggle(isOn: $isRemoteAIClassificationEnabled) {
                    Label("远程 AI 分类", systemImage: "sparkles")
                }

                Toggle(isOn: $isCloudSyncEnabled) {
                    Label("iCloud 同步", systemImage: "icloud")
                }

                Toggle(isOn: appLockBinding) {
                    Label("Face ID / 设备锁", systemImage: "faceid")
                }
            } footer: {
                Text("远程 AI 和 iCloud 同步默认关闭。开启远程 AI 后仅发送脱敏 OCR 片段；开启 iCloud 后数据写入用户私有 CloudKit 数据库。")
            }

            Section("本地数据") {
                Button {
                    exportLocalData()
                } label: {
                    Label(isExporting ? "正在准备导出…" : "导出本地数据", systemImage: "square.and.arrow.up")
                }
                .disabled(isExporting)

                Button(role: .destructive) {
                    isDeleteConfirmationPresented = true
                } label: {
                    Label("删除所有本地数据", systemImage: "trash")
                }
            } footer: {
                Text("导出会生成 PDF 文件和 metadata.json；删除会移除本机文档、OCR 结果、PDF、缩略图、标签、最近搜索和分类反馈记录。")
            }
        }
        .navigationTitle("隐私与数据")
        .sheet(item: $exportResult) { result in
            DocumentExportShareSheet(fileURLs: result.fileURLs)
        }
        .confirmationDialog(
            "删除所有本地数据？",
            isPresented: $isDeleteConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("删除所有本地数据", role: .destructive) {
                deleteAllLocalData()
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("该操作会删除本机保存的文档、文件和本地记录，无法撤销。若已开启 iCloud，请先阅读云端删除说明。")
        }
        .alert(item: $alertMessage) { message in
            Alert(
                title: Text(message.title),
                message: Text(message.detail),
                dismissButton: .default(Text("知道了"))
            )
        }
    }

    /// Face ID/设备锁开关绑定。
    ///
    /// 开启前先进行一次本机身份验证，避免用户误开启后立即被锁在应用外。
    private var appLockBinding: Binding<Bool> {
        Binding(
            get: { isAppLockEnabled },
            set: { isEnabled in
                if isEnabled {
                    authenticateBeforeEnablingAppLock()
                } else {
                    isAppLockEnabled = false
                }
            }
        )
    }

    /// 生成本地导出包并弹出系统分享面板。
    ///
    /// 副作用：在临时目录创建导出文件夹、复制 PDF、写入 metadata.json；不会修改 SwiftData 记录。
    private func exportLocalData() {
        guard let fileStore else {
            alertMessage = .error(title: "导出失败", detail: "无法访问本地文件目录，请稍后重试。")
            return
        }

        isExporting = true
        defer { isExporting = false }

        do {
            let result = try DocumentDataExportService(fileStore: fileStore).export(documents: documents)
            exportResult = result
            AppLogger.app.info(
                "本地数据导出包已生成，documentCount: \(result.documentCount, privacy: .public), pdfCount: \(result.exportedPDFCount, privacy: .public)"
            )
        } catch {
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            AppLogger.app.error("本地数据导出失败：\(safeDetail, privacy: .public)")
            alertMessage = .error(title: "导出失败", detail: "无法生成本地数据导出包：\(safeDetail)")
        }
    }

    /// 删除本机保存的所有用户数据。
    ///
    /// 副作用：删除每份文档的文件目录、SwiftData 文档/标签记录，并清理最近搜索与分类反馈等 UserDefaults 数据。
    private func deleteAllLocalData() {
        guard let fileStore else {
            alertMessage = .error(title: "删除失败", detail: "无法访问本地文件目录，请稍后重试。")
            return
        }

        do {
            // 先清理文件，再删除数据库记录，避免记录消失后遗留无法定位的本地文件目录。
            for document in documents {
                try fileStore.deleteDocumentDirectory(documentID: document.id)
            }

            for document in documents {
                modelContext.delete(document)
            }

            for tag in allTags {
                modelContext.delete(tag)
            }

            UserDefaults.standard.removeObject(forKey: PrivacySettingsKeys.recentSearches)
            UserDefaults.standard.removeObject(forKey: PrivacySettingsKeys.classificationFeedbackRecords)
            UserDefaults.standard.removeObject(forKey: RemoteAIClassificationSettings.isEnabledKey)
            UserDefaults.standard.removeObject(forKey: CloudSyncSettings.isEnabledKey)
            UserDefaults.standard.removeObject(forKey: PrivacySettingsKeys.isAppLockEnabled)
            isRemoteAIClassificationEnabled = false
            isCloudSyncEnabled = false
            isAppLockEnabled = false
            try modelContext.save()

            AppLogger.app.info("本地数据已清空，documentCount: \(documents.count, privacy: .public)")
            alertMessage = .success(title: "已删除本地数据", detail: "本机文档、文件、标签、最近搜索、分类反馈记录和隐私开关已重置。")
        } catch {
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            AppLogger.app.error("删除本地数据失败：\(safeDetail, privacy: .public)")
            alertMessage = .error(title: "删除失败", detail: "无法删除全部本地数据：\(safeDetail)")
        }
    }

    /// 启用应用锁前执行一次本机认证。
    private func authenticateBeforeEnablingAppLock() {
#if canImport(LocalAuthentication)
        Task { @MainActor in
            let context = LAContext()
            context.localizedCancelTitle = "取消"
            var policyError: NSError?

            guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
                let detail = policyError?.localizedDescription ?? "当前设备未配置 Face ID、Touch ID 或设备密码。"
                alertMessage = .error(title: "无法启用应用锁", detail: detail)
                isAppLockEnabled = false
                return
            }

            do {
                let isAuthenticated = try await context.evaluatePolicy(
                    .deviceOwnerAuthentication,
                    localizedReason: "启用后，打开 ScanMind 需要通过 Face ID、Touch ID 或设备密码验证。"
                )
                self.isAppLockEnabled = isAuthenticated
                if isAuthenticated {
                    alertMessage = .success(title: "已启用应用锁", detail: "下次从后台返回或重新打开应用时将要求身份验证。")
                }
            } catch {
                let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
                alertMessage = .error(title: "无法启用应用锁", detail: safeDetail)
                isAppLockEnabled = false
            }
        }
#else
        alertMessage = .error(title: "无法启用应用锁", detail: "当前平台不支持本机身份验证。")
        isAppLockEnabled = false
#endif
    }
}

/// 应用启动/回前台时的隐私锁容器。
///
/// 当用户启用 Face ID/设备锁后，该容器会在显示主界面前先完成本机身份验证。
struct AppLockGateView<Content: View>: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PrivacySettingsKeys.isAppLockEnabled) private var isAppLockEnabled = false

    @State private var isAuthenticated = false
    @State private var isAuthenticating = false
    @State private var authenticationError: String?

    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        Group {
            if !isAppLockEnabled || isAuthenticated {
                content
            } else {
                AppLockScreen(
                    isAuthenticating: isAuthenticating,
                    errorMessage: authenticationError,
                    onUnlock: { Task { await authenticateIfNeeded() } }
                )
            }
        }
        .task {
            await authenticateIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            guard isAppLockEnabled else { return }
            if phase == .active {
                Task { await authenticateIfNeeded() }
            } else {
                // 离开前台后立即重置状态，避免任务切换器返回时短暂露出文档内容。
                isAuthenticated = false
            }
        }
        .onChange(of: isAppLockEnabled) { _, isEnabled in
            if isEnabled {
                isAuthenticated = false
                Task { await authenticateIfNeeded() }
            } else {
                isAuthenticated = true
                authenticationError = nil
            }
        }
    }

    /// 在需要时执行本机身份验证。
    @MainActor
    private func authenticateIfNeeded() async {
        guard isAppLockEnabled, !isAuthenticated, !isAuthenticating else { return }

#if canImport(LocalAuthentication)
        isAuthenticating = true
        defer { isAuthenticating = false }

        let context = LAContext()
        context.localizedCancelTitle = "稍后"
        var policyError: NSError?

        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
            authenticationError = policyError?.localizedDescription ?? "当前设备未配置 Face ID、Touch ID 或设备密码。"
            return
        }

        do {
            let didAuthenticate = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "解锁 ScanMind 以查看本机文档。"
            )
            isAuthenticated = didAuthenticate
            authenticationError = didAuthenticate ? nil : "未通过身份验证。"
        } catch {
            authenticationError = AppLogSanitizer.redacted(error.localizedDescription)
        }
#else
        authenticationError = "当前平台不支持本机身份验证。"
#endif
    }
}

/// 应用锁界面。
private struct AppLockScreen: View {
    let isAuthenticating: Bool
    let errorMessage: String?
    let onUnlock: () -> Void

    var body: some View {
        VStack(spacing: DesignTokens.Spacing.medium) {
            Image(systemName: "lock.shield")
                .font(.system(size: 54, weight: .semibold))
                .foregroundStyle(DesignTokens.ColorToken.accent)

            Text("ScanMind 已锁定")
                .font(DesignTokens.FontToken.largeTitle)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)

            Text("为了保护本机文档，请先通过 Face ID、Touch ID 或设备密码验证。")
                .font(DesignTokens.FontToken.body)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                .multilineTextAlignment(.center)

            if let errorMessage {
                Text(errorMessage)
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Button(action: onUnlock) {
                Label(isAuthenticating ? "验证中…" : "解锁", systemImage: "faceid")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isAuthenticating)
        }
        .padding(DesignTokens.Spacing.large)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignTokens.ColorToken.pageBackground.ignoresSafeArea())
    }
}

/// 隐私处理说明页。
private struct PrivacyNoticeView: View {
    var body: some View {
        List {
            PrivacyNoticeSection(
                title: "默认本地处理",
                systemImage: "iphone",
                details: [
                    "扫描图片、PDF、缩略图和 OCR 文本默认保存在本机应用沙盒。",
                    "OCR 默认使用 Apple Vision 在设备本地完成。",
                    "文档内容不会写入调试日志。"
                ]
            )

            PrivacyNoticeSection(
                title: "可选远程能力",
                systemImage: "network",
                details: [
                    "远程 AI 分类默认关闭。",
                    "开启后也只发送经过手机号、身份证号、邮箱等规则脱敏后的 OCR 片段。",
                    "未配置服务端或网络失败时会自动回退本地规则分类。"
                ]
            )

            PrivacyNoticeSection(
                title: "可选 iCloud 同步",
                systemImage: "icloud",
                details: [
                    "iCloud 同步默认关闭。",
                    "开启后文档元数据、OCR 文本、PDF 和缩略图会保存到用户私有 CloudKit 数据库。",
                    "同步失败摘要只展示计数和非敏感状态。"
                ]
            )
        }
        .navigationTitle("隐私说明")
    }
}

/// 隐私说明中的单个分组。
private struct PrivacyNoticeSection: View {
    let title: String
    let systemImage: String
    let details: [String]

    var body: some View {
        Section {
            ForEach(details, id: \.self) { detail in
                Label(detail, systemImage: "checkmark.circle")
            }
        } header: {
            Label(title, systemImage: systemImage)
        }
    }
}

/// 云端删除说明页。
private struct CloudDeletionGuideView: View {
    var body: some View {
        List {
            Section("在 App 内") {
                Label("关闭“iCloud 同步”开关，阻止后续上传。", systemImage: "1.circle")
                Label("如需删除本机数据，返回“隐私与数据”执行“删除所有本地数据”。", systemImage: "2.circle")
                Label("已同步的单份文档可在回收站中永久删除；删除状态会在下一次同步时传递到其他设备。", systemImage: "3.circle")
            }

            Section("在系统设置中") {
                Text("如需清除 ScanMind 在 iCloud 私有数据库中的全部数据，请前往 iOS 设置 → Apple ID → iCloud → 管理账户储存空间，找到 ScanMind 后删除其 iCloud 数据。具体入口可能随 iOS 版本变化。")
                    .font(DesignTokens.FontToken.body)
            }

            Section("注意事项") {
                Text("删除云端数据前建议先导出本地数据。若多设备仍开启 iCloud 同步，未删除的设备可能会再次上传本地副本。")
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(DesignTokens.ColorToken.secondaryText)
            }
        }
        .navigationTitle("云端删除")
    }
}

/// App 内隐私政策展示页。
private struct PrivacyPolicyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.medium) {
                Text("ScanMind 隐私政策")
                    .font(DesignTokens.FontToken.largeTitle)

                PolicyParagraph(title: "我们收集的数据", body: "ScanMind 会在本机保存用户导入或扫描的文档、PDF、缩略图、OCR 文本、分类、标签、搜索记录和订阅状态。")
                PolicyParagraph(title: "数据用途", body: "这些数据用于文档库展示、搜索、OCR、自动分类、iCloud 同步、订阅权益判断和本地导出。")
                PolicyParagraph(title: "默认本地优先", body: "OCR 和规则分类默认在设备本地运行。远程 AI 与 iCloud 同步均默认关闭，需要用户主动开启。")
                PolicyParagraph(title: "远程 AI", body: "开启远程 AI 后，应用只发送脱敏后的 OCR 文本片段用于分类建议；当前 MVP 未配置服务端时会自动回退本地规则。")
                PolicyParagraph(title: "iCloud", body: "开启 iCloud 同步后，数据保存到用户私有 CloudKit 数据库，用于同一 Apple ID 设备间同步。")
                PolicyParagraph(title: "数据控制", body: "用户可以在“隐私与数据”页面导出 PDF 与 metadata.json，也可以删除本机全部数据。云端删除请参考“云端删除说明”。")
                PolicyParagraph(title: "第三方 SDK", body: "MVP 未集成第三方分析、广告或崩溃采集 SDK；仅使用 Apple 系统框架和 StoreKit。")
            }
            .padding(DesignTokens.Spacing.medium)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("隐私政策")
    }
}

/// 隐私政策段落。
private struct PolicyParagraph: View {
    let title: String
    let body: String

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
            Text(title)
                .font(DesignTokens.FontToken.headline)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)
            Text(body)
                .font(DesignTokens.FontToken.body)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
        }
    }
}

/// 本地数据导出服务。
///
/// 该服务只读取当前 SwiftData 文档快照和本地 FileStore，不上传任何数据；导出结果写入临时目录并交给系统分享面板。
private struct DocumentDataExportService {
    private let fileStore: FileStore
    private let fileManager: FileManager

    init(fileStore: FileStore, fileManager: FileManager = .default) {
        self.fileStore = fileStore
        self.fileManager = fileManager
    }

    /// 导出 PDF 文件和 metadata.json。
    ///
    /// - Parameter documents: 要导出的文档列表，通常包含全部本地文档和回收站文档。
    /// - Returns: 可交给系统分享面板的一组文件 URL。
    /// - Throws: 临时目录创建、PDF 复制或 JSON 写入失败时抛出底层错误。
    func export(documents: [ScanDocument]) throws -> DocumentDataExportResult {
        try cleanupPreviousExports()

        let exportDate = Date()
        let exportDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("ScanMindExport-\(Self.timestampFormatter.string(from: exportDate))", isDirectory: true)
        let pdfDirectory = exportDirectory.appendingPathComponent("PDF", isDirectory: true)
        try fileManager.createDirectory(at: pdfDirectory, withIntermediateDirectories: true)

        var exportedPDFFileNames: [UUID: String] = [:]
        var exportedPDFURLs: [URL] = []
        var usedFileNames: Set<String> = []

        for document in documents.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            guard let relativePDFPath = document.localPDFPath else { continue }
            let sourceURL = fileStore.url(for: relativePDFPath)
            guard fileManager.fileExists(atPath: sourceURL.path) else { continue }

            let fileName = uniquePDFFileName(for: document, usedFileNames: &usedFileNames)
            let destinationURL = pdfDirectory.appendingPathComponent(fileName)
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
            exportedPDFFileNames[document.id] = "PDF/\(fileName)"
            exportedPDFURLs.append(destinationURL)
        }

        let payload = DocumentDataExportPayload(
            exportedAt: exportDate,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            documents: documents.map { document in
                DocumentMetadataExport(document: document, exportedPDFPath: exportedPDFFileNames[document.id])
            }
        )
        let metadataURL = exportDirectory.appendingPathComponent("metadata.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(payload).write(to: metadataURL, options: .atomic)

        return DocumentDataExportResult(
            rootDirectory: exportDirectory,
            fileURLs: [metadataURL] + exportedPDFURLs,
            documentCount: documents.count,
            exportedPDFCount: exportedPDFURLs.count
        )
    }

    /// 清理旧的临时导出目录，避免多次导出占用过多沙盒临时空间。
    private func cleanupPreviousExports() throws {
        let temporaryDirectory = fileManager.temporaryDirectory
        let contents = try fileManager.contentsOfDirectory(at: temporaryDirectory, includingPropertiesForKeys: nil)
        for url in contents where url.lastPathComponent.hasPrefix("ScanMindExport-") {
            try? fileManager.removeItem(at: url)
        }
    }

    /// 生成去重后的 PDF 文件名。
    private func uniquePDFFileName(for document: ScanDocument, usedFileNames: inout Set<String>) -> String {
        let baseName = sanitizedFileNameBase(document.title)
        let shortID = String(document.id.uuidString.prefix(8))
        var candidate = "\(baseName)-\(shortID).pdf"
        var index = 2

        while usedFileNames.contains(candidate) {
            candidate = "\(baseName)-\(shortID)-\(index).pdf"
            index += 1
        }

        usedFileNames.insert(candidate)
        return candidate
    }

    /// 将文档标题转换为适合文件系统的短文件名。
    private func sanitizedFileNameBase(_ title: String) -> String {
        let invalidCharacters = CharacterSet(charactersIn: "/\\?%*|\"<>:\n\r\t")
        let sanitized = title
            .components(separatedBy: invalidCharacters)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyName = sanitized.isEmpty ? "document" : sanitized
        return String(nonEmptyName.prefix(60))
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}

/// 本地导出结果。
private struct DocumentDataExportResult: Identifiable {
    let id = UUID()
    let rootDirectory: URL
    let fileURLs: [URL]
    let documentCount: Int
    let exportedPDFCount: Int
}

/// 导出的 metadata.json 根对象。
private struct DocumentDataExportPayload: Encodable {
    let exportedAt: Date
    let appVersion: String
    let schemaVersion = 1
    let documents: [DocumentMetadataExport]
}

/// 单份文档的导出元数据。
///
/// 有意不包含 OCR 全文，避免用户分享导出包时把敏感文本混入 metadata；完整文档内容通过 PDF 文件导出。
private struct DocumentMetadataExport: Encodable {
    let id: UUID
    let title: String
    let categoryId: String
    let categoryName: String
    let tagNames: [String]
    let source: String
    let status: String
    let syncStatus: String
    let createdAt: Date
    let updatedAt: Date
    let documentDate: Date?
    let isStarred: Bool
    let isDeleted: Bool
    let deletedAt: Date?
    let pageCount: Int
    let ocrCharacterCount: Int
    let summary: String?
    let exportedPDFPath: String?

    init(document: ScanDocument, exportedPDFPath: String?) {
        id = document.id
        title = document.title
        categoryId = document.categoryId
        categoryName = DocumentCategoryCatalog.name(for: document.categoryId)
        tagNames = document.tagNames
        source = document.source.title
        status = document.status.title
        syncStatus = document.syncStatus.title
        createdAt = document.createdAt
        updatedAt = document.updatedAt
        documentDate = document.documentDate
        isStarred = document.isStarred
        isDeleted = document.isDeleted
        deletedAt = document.deletedAt
        pageCount = document.pageCount
        ocrCharacterCount = document.fullTextPreview.count
        summary = document.summary
        self.exportedPDFPath = exportedPDFPath
    }
}

/// 隐私设置页 Alert 数据。
private struct PrivacySettingsAlert: Identifiable {
    let id = UUID()
    let title: String
    let detail: String

    static func success(title: String, detail: String) -> Self {
        Self(title: title, detail: detail)
    }

    static func error(title: String, detail: String) -> Self {
        Self(title: title, detail: detail)
    }
}

#if canImport(UIKit)
/// 多文件分享面板。
private struct DocumentExportShareSheet: UIViewControllerRepresentable {
    let fileURLs: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: fileURLs, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {
        // 分享面板无需响应 SwiftUI 刷新；保持空实现避免重复创建分享任务。
    }
}
#else
/// 非 UIKit 平台的分享占位。
private struct DocumentExportShareSheet: View {
    let fileURLs: [URL]

    var body: some View {
        ContentUnavailableView(
            "当前平台不支持分享",
            systemImage: "square.and.arrow.up",
            description: Text("导出文件已生成，但系统分享面板仅在支持 UIKit 的平台可用。")
        )
    }
}
#endif

#Preview {
    NavigationStack {
        PrivacySettingsView()
    }
}