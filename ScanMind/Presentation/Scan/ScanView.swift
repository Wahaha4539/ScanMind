import AVFoundation
import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#endif

/// 扫描 Tab 的入口页面。
///
/// 页面负责呈现三种创建文档来源：扫描和相册导入进入页面确认流程；PDF 导入会直接创建
/// 文档记录，后续 D 系列任务再补齐 PDF 预览、缩略图和统一保存事务。
struct ScanView: View {
    @Environment(\.appDependencies) private var dependencies
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var entitlementManager: EntitlementManager

    @State private var isStartingScan = false
    @State private var isImportingPhotos = false
    @State private var isImportingPDF = false
    @State private var isSavingDocument = false
    @State private var isPhotoPickerPresented = false
    @State private var isPDFImporterPresented = false
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var lastScanResult: ScanCaptureResult?
    @State private var confirmationResult: ScanCaptureResult?
    @State private var statusMessage: ScanStatusMessage?
    @State private var toastMessage: ScanToastMessage?
    @State private var failureAlert: ScanFailureAlert?
    @State private var paywallReason: PaywallTriggerReason?

#if canImport(UIKit)
    @State private var presenter: UIViewController?
#endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.large) {
                    ScanHeaderView()

                    VStack(spacing: DesignTokens.Spacing.medium) {
                        ForEach(ScanEntry.allCases) { entry in
                            ScanEntryCard(
                                entry: entry,
                                isLoading: isEntryLoading(entry),
                                isDisabled: isBusy,
                                action: { handleEntryTap(entry) }
                            )
                        }
                    }

                    if let statusMessage {
                        ScanStatusCard(message: statusMessage)
                    }

                    if let lastScanResult {
                        ScanResultSummaryCard(result: lastScanResult) {
                            confirmationResult = lastScanResult
                        }
                    }
                }
                .padding(DesignTokens.Spacing.medium)
            }
            .background(DesignTokens.ColorToken.pageBackground.ignoresSafeArea())
#if canImport(UIKit)
            .background(
                PresenterResolver { resolvedPresenter in
                    if presenter !== resolvedPresenter {
                        presenter = resolvedPresenter
                    }
                }
            )
#endif
            .navigationTitle("扫描")
            .navigationDestination(isPresented: confirmationBinding) {
                if let confirmationResult {
                    ScanConfirmationView(scanResult: confirmationResult) { scanResult, pages, classificationResult in
                        saveConfirmedScanResult(scanResult, pages: pages, classificationResult: classificationResult)
                    }
                }
            }
            .photosPicker(
                isPresented: $isPhotoPickerPresented,
                selection: $selectedPhotoItems,
                maxSelectionCount: 20,
                matching: .images,
                preferredItemEncoding: .automatic
            )
            .onChange(of: selectedPhotoItems) { _, items in
                guard !items.isEmpty else { return }
                Task { await importPhotoItems(items) }
            }
            .fileImporter(
                isPresented: $isPDFImporterPresented,
                allowedContentTypes: [.pdf]
            ) { result in
                Task { @MainActor in
                    handlePDFImportResult(result)
                }
            }
            .alert(item: $failureAlert) { alert in
                if alert.showsSettingsButton {
                    return Alert(
                        title: Text(alert.title),
                        message: Text(alert.detail),
                        primaryButton: .default(Text("打开设置"), action: openAppSettings),
                        secondaryButton: .cancel(Text("知道了"))
                    )
                }

                return Alert(
                    title: Text(alert.title),
                    message: Text(alert.detail),
                    dismissButton: .default(Text("知道了"))
                )
            }
            .sheet(item: $paywallReason) { reason in
                NavigationStack {
                    PaywallView(reason: reason)
                }
            }
            .task {
                entitlementManager.refreshQuota()
            }
        }
        .overlay(alignment: .bottom) {
            if let toastMessage {
                ScanToastView(message: toastMessage)
                    .padding(DesignTokens.Spacing.medium)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private var isBusy: Bool {
        isStartingScan || isImportingPhotos || isImportingPDF || isSavingDocument
    }

    /// 返回指定入口是否正在执行异步采集流程。
    private func isEntryLoading(_ entry: ScanEntry) -> Bool {
        switch entry {
        case .document:
            return isStartingScan
        case .photoLibrary:
            return isImportingPhotos
        case .pdfFile:
            return isImportingPDF
        }
    }

    private var confirmationBinding: Binding<Bool> {
        Binding(
            get: { confirmationResult != nil },
            set: { isPresented in
                if !isPresented {
                    confirmationResult = nil
                }
            }
        )
    }

    /// 处理三个入口的点击事件。
    ///
    /// 扫描入口会启动系统文档扫描器；相册入口展示 `PhotosPicker` 多选图片；PDF 入口展示
    /// 系统文件选择器并限制为 PDF 类型。
    private func handleEntryTap(_ entry: ScanEntry) {
        guard entitlementManager.canUse(.scan) else {
            paywallReason = .scanQuotaExceeded
            return
        }

        switch entry {
        case .document:
            Task { await startDocumentScan() }
        case .photoLibrary:
            isPhotoPickerPresented = true
        case .pdfFile:
            isPDFImporterPresented = true
        }
    }

    /// 处理 Files PDF 选择结果。
    ///
    /// 用户取消选择时系统通常不会回调；若系统返回错误，则展示 Alert，避免失败只停留在页面卡片上。
    @MainActor
    private func handlePDFImportResult(_ result: Result<URL, Error>) {
        switch result {
        case let .success(url):
            importPDFFile(from: url)
        case let .failure(error):
            showFailure(title: "PDF 选择失败", detail: AppLogSanitizer.redacted(error.localizedDescription))
        }
    }

    /// 从 Files 导入 PDF，并立即创建文档记录。
    ///
    /// 副作用：复制 PDF 到 `LocalFileStore` 永久目录，创建 `ScanDocument` 并保存 SwiftData；如果数据库
    /// 保存失败，会删除刚复制的文件目录，避免出现没有文档记录的孤儿 PDF。
    @MainActor
    private func importPDFFile(from sourceURL: URL) {
        guard !isImportingPDF else { return }
        guard entitlementManager.canUse(.scan) else {
            paywallReason = .scanQuotaExceeded
            return
        }

        isImportingPDF = true
        statusMessage = .progress(title: "正在导入 PDF", detail: "正在复制文件并创建文档记录。")
        defer { isImportingPDF = false }

        do {
            let document = try createDocument(fromPDFAt: sourceURL)
            entitlementManager.consumeFreeUsage([.scan])
            statusMessage = .success(
                title: "PDF 导入完成",
                detail: "已创建文档“\(document.title)”，可在文档库中查看。"
            )
        } catch {
            showFailure(title: "PDF 导入失败", detail: AppLogSanitizer.redacted(error.localizedDescription))
        }
    }

    /// 创建 PDF 文档记录并保存本地文件。
    ///
    /// - Parameter sourceURL: `fileImporter` 返回的原始 PDF URL。
    /// - Returns: 已保存到 SwiftData 的文档对象。
    /// - Throws: 文件访问、复制或 SwiftData 保存失败时抛出底层错误。
    private func createDocument(fromPDFAt sourceURL: URL) throws -> ScanDocument {
        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let documentID = UUID()
        let fileStore = try LocalFileStore()
        let relativePDFPath = try fileStore.copyFile(
            from: sourceURL,
            documentID: documentID,
            kind: .pdf,
            fileName: importedPDFFileName(from: sourceURL)
        )
        let pdfURL = fileStore.url(for: relativePDFPath)
        let thumbnailPath = try makePDFThumbnailPath(
            pdfURL: pdfURL,
            documentID: documentID,
            fileStore: fileStore
        )
        let document = ScanDocument(
            id: documentID,
            title: importedPDFTitle(from: sourceURL),
            source: .fileImport,
            status: .draft,
            localPDFPath: relativePDFPath,
            thumbnailPath: thumbnailPath
        )

        modelContext.insert(document)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(document)
            try? fileStore.deleteDocumentDirectory(documentID: documentID)
            throw error
        }

        return document
    }

    /// 为导入的 PDF 生成 200x280 首页封面，并保存到文档 thumb 目录。
    private func makePDFThumbnailPath(pdfURL: URL, documentID: UUID, fileStore: FileStore) throws -> String {
        let thumbnailData = try DocumentThumbnailGenerator().makePDFThumbnailData(from: pdfURL)
        return try fileStore.save(
            thumbnailData,
            documentID: documentID,
            kind: .thumb,
            fileName: "thumbnail.jpg"
        )
    }

    /// 从导入 URL 生成用户可读标题。
    private func importedPDFTitle(from sourceURL: URL) -> String {
        let title = sourceURL.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "导入 PDF" : title
    }

    /// 保留原始 PDF 文件名；若系统返回的 URL 缺少扩展名，则补齐 `.pdf`。
    private func importedPDFFileName(from sourceURL: URL) -> String {
        let fileName = sourceURL.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fileName.isEmpty else { return "imported.pdf" }
        return fileName.lowercased().hasSuffix(".pdf") ? fileName : "\(fileName).pdf"
    }

    /// 保存确认页中的扫描结果。
    ///
    /// 副作用：将临时图片复制到永久目录、生成 PDF 与封面、写入 SwiftData，并在成功后关闭确认页和后台触发 OCR。
    @MainActor
    private func saveConfirmedScanResult(
        _ scanResult: ScanCaptureResult,
        pages: [ScannedPage],
        classificationResult: DocumentClassificationResult?
    ) {
        guard !isSavingDocument else { return }
        guard entitlementManager.canUse(.scan) else {
            paywallReason = .scanQuotaExceeded
            return
        }
        guard entitlementManager.canUse(.ocr) else {
            paywallReason = .ocrQuotaExceeded
            return
        }

        isSavingDocument = true
        statusMessage = .progress(title: "正在保存文档", detail: "正在生成 PDF、封面并写入文档库。")
        defer { isSavingDocument = false }

        do {
            let saveUseCase = try makeSaveDocumentUseCase()
            let document = try saveUseCase.execute(
                input: SaveDocumentInput(
                    scanResult: scanResult,
                    pages: pages,
                    classificationResult: classificationResult
                )
            )
            lastScanResult = nil
            confirmationResult = nil
            entitlementManager.consumeFreeUsage([.scan, .ocr])
            statusMessage = .success(
                title: "保存成功",
                detail: "已生成 PDF 并保存文档“\(document.title)”，OCR 将在后台自动识别。"
            )
            showToast(title: "保存成功", detail: "已保存到文档库，后台正在自动 OCR。")
        } catch {
            showFailure(title: "保存失败", detail: AppLogSanitizer.redacted(error.localizedDescription))
        }
    }

    /// 创建扫描保存用例。
    ///
    /// 这里按需创建仓储和文件存储，避免入口页长期持有可能抛错的文件系统依赖。
    private func makeSaveDocumentUseCase() throws -> SaveDocumentUseCase {
        SaveDocumentUseCase(
            repository: SwiftDataDocumentRepository(modelContext: modelContext),
            fileStore: try LocalFileStore(),
            ocrQueueManager: OCRQueueManager(service: dependencies.makeOCRService())
        )
    }

    /// 将 `PhotosPicker` 选中的图片复制到临时目录，并进入确认页。
    ///
    /// 副作用：读取用户选择的相册图片、转码为临时 JPEG，并更新入口页状态；不会写入数据库或永久目录，
    /// 后续 D 系列保存流程会统一接管文件生命周期。
    @MainActor
    private func importPhotoItems(_ items: [PhotosPickerItem]) async {
        guard !isImportingPhotos else { return }
        guard entitlementManager.canUse(.scan) else {
            paywallReason = .scanQuotaExceeded
            selectedPhotoItems = []
            return
        }

        isImportingPhotos = true
        statusMessage = .progress(
            title: "正在导入图片",
            detail: "正在读取相册中的 \(items.count) 张图片。"
        )
        defer {
            isImportingPhotos = false
            selectedPhotoItems = []
        }

        do {
            let result = try await PhotoLibraryScanImporter().importItems(items)
            lastScanResult = result
            confirmationResult = result
            statusMessage = .success(
                title: "相册导入完成",
                detail: "已导入 \(result.pages.count) 张图片，可在确认页检查、删除或排序。"
            )
        } catch {
            if isPermissionDenied(error) {
                showFailure(
                    title: "相册权限受限",
                    detail: "无法读取所选图片。请在系统设置中允许 ScanMind 访问照片，或重新选择可访问的图片。",
                    showsSettingsButton: true
                )
            } else {
                showFailure(title: "相册导入失败", detail: AppLogSanitizer.redacted(error.localizedDescription))
            }
        }
    }

    /// 启动 VisionKit 文档扫描。
    ///
    /// 副作用：展示系统扫描界面，并在扫描完成后把临时图片路径保存在 `lastScanResult` 中；不写入数据库，
    /// 因为扫描确认页、PDF 生成和事务化保存分别由后续任务负责。
    @MainActor
    private func startDocumentScan() async {
        guard !isStartingScan else { return }
        guard entitlementManager.canUse(.scan) else {
            paywallReason = .scanQuotaExceeded
            return
        }
        guard await ensureCameraPermissionIfNeeded() else { return }

        isStartingScan = true
        statusMessage = .progress(
            title: "正在启动扫描",
            detail: "请在系统扫描界面中拍摄或导入页面。"
        )
        defer { isStartingScan = false }

#if canImport(UIKit)
        let scanService = dependencies.makeScanCaptureService(presenter)
        guard scanService.isAvailable() else {
            showFailure(
                title: "当前设备不支持扫描",
                detail: "VisionKit 文档扫描需要 iOS 真机能力支持。"
            )
            return
        }

        do {
            let result = try await scanService.startScan(configuration: .init())
            lastScanResult = result
            confirmationResult = result
            statusMessage = .success(
                title: "扫描完成",
                detail: "已获取 \(result.pages.count) 页，后续会进入扫描结果确认页。"
            )
        } catch let error as ScanCaptureError where error == .cancelled {
            statusMessage = .info(title: "已取消扫描", detail: "可以随时重新点击“扫描文档”开始。")
        } catch {
            if isPermissionDenied(error) {
                showFailure(
                    title: "相机权限受限",
                    detail: "无法启动文档扫描。请在系统设置中允许 ScanMind 使用相机后重试。",
                    showsSettingsButton: true
                )
            } else {
                showFailure(title: "扫描启动失败", detail: AppLogSanitizer.redacted(error.localizedDescription))
            }
        }
#else
        showFailure(
            title: "当前平台不支持扫描",
            detail: "文档扫描入口仅在 iOS 设备上可用。"
        )
#endif
    }

    /// 同步展示失败状态卡片和 Alert。
    private func showFailure(title: String, detail: String, showsSettingsButton: Bool = false) {
        statusMessage = .failure(title: title, detail: detail)
        failureAlert = ScanFailureAlert(title: title, detail: detail, showsSettingsButton: showsSettingsButton)
    }

    /// 检查相机权限，拒绝或受限时给出可操作的系统设置引导。
    ///
    /// VisionKit 会使用相机；提前检查可避免系统扫描器启动失败后只显示不可理解的底层错误。
    @MainActor
    private func ensureCameraPermissionIfNeeded() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            let isGranted = await AVCaptureDevice.requestVideoAccess()
            if !isGranted {
                showFailure(
                    title: "相机权限受限",
                    detail: "需要相机权限才能扫描纸质文档。请在系统设置中允许 ScanMind 使用相机。",
                    showsSettingsButton: true
                )
            }
            return isGranted
        case .denied, .restricted:
            showFailure(
                title: "相机权限受限",
                detail: "需要相机权限才能扫描纸质文档。请在系统设置中允许 ScanMind 使用相机。",
                showsSettingsButton: true
            )
            return false
        @unknown default:
            showFailure(title: "无法检查相机权限", detail: "请确认系统隐私设置后重试。")
            return false
        }
    }

    /// 判断系统错误是否属于权限拒绝类错误。
    private func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        let lowercasedText = [nsError.domain, nsError.localizedDescription, nsError.localizedFailureReason]
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")
        return lowercasedText.contains("permission") ||
            lowercasedText.contains("denied") ||
            lowercasedText.contains("not authorized") ||
            lowercasedText.contains("unauthorized") ||
            lowercasedText.contains("无权限") ||
            lowercasedText.contains("拒绝") ||
            lowercasedText.contains("授权")
    }

    /// 打开当前 App 的系统设置页，供用户恢复相机或相册权限。
    private func openAppSettings() {
#if canImport(UIKit)
        guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(settingsURL)
#endif
    }

    /// 展示短暂成功提示。
    ///
    /// 副作用：更新扫描页底部 Toast 状态，并在短延迟后自动隐藏，避免用户保存成功后还需手动关闭提示。
    private func showToast(title: String, detail: String) {
        let message = ScanToastMessage(title: title, detail: detail)
        withAnimation(.snappy) {
            toastMessage = message
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard toastMessage?.id == message.id else { return }
            withAnimation(.snappy) {
                toastMessage = nil
            }
        }
    }
}

/// 扫描入口类型。
///
/// 集中维护标题、说明和图标，确保入口卡片与后续可访问性文案保持一致。
private enum ScanEntry: CaseIterable, Hashable, Identifiable {
    case document
    case photoLibrary
    case pdfFile

    var id: Self { self }

    var title: String {
        switch self {
        case .document:
            return "扫描文档"
        case .photoLibrary:
            return "导入图片"
        case .pdfFile:
            return "导入 PDF"
        }
    }

    var subtitle: String {
        switch self {
        case .document:
            return "调用系统文档相机，适合纸质票据、合同和证件。"
        case .photoLibrary:
            return "从相册选择一张或多张图片，后续进入确认页。"
        case .pdfFile:
            return "从 Files 选择已有 PDF，后续保存到文档库。"
        }
    }

    var systemImage: String {
        switch self {
        case .document:
            return "camera.viewfinder"
        case .photoLibrary:
            return "photo.on.rectangle.angled"
        case .pdfFile:
            return "doc.richtext"
        }
    }

    var badgeText: String {
        switch self {
        case .document, .photoLibrary, .pdfFile:
            return "可用"
        }
    }

    var tint: Color {
        switch self {
        case .document:
            return DesignTokens.ColorToken.accent
        case .photoLibrary:
            return .orange
        case .pdfFile:
            return .red
        }
    }

    var accessibilityHint: String {
        switch self {
        case .document:
            return "启动系统文档扫描器"
        case .photoLibrary:
            return "打开相册并选择一张或多张图片"
        case .pdfFile:
            return "打开 Files 并选择一个 PDF 文件"
        }
    }
}

/// 采集失败 Alert 数据。
private struct ScanFailureAlert: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let showsSettingsButton: Bool
}

/// 扫描页底部 Toast 数据。
private struct ScanToastMessage: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let detail: String
}

/// 扫描页底部短提示。
private struct ScanToastView: View {
    let message: ScanToastMessage

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.small) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
                Text(message.title)
                    .font(DesignTokens.FontToken.headline)
                    .foregroundStyle(DesignTokens.ColorToken.primaryText)
                Text(message.detail)
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(DesignTokens.ColorToken.secondaryText)
            }
        }
        .padding(DesignTokens.Spacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large))
        .shadow(color: Color.black.opacity(0.16), radius: 14, x: 0, y: 8)
        .accessibilityElement(children: .combine)
    }
}

/// 扫描入口页顶部说明。
private struct ScanHeaderView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xSmall) {
            Text("创建新文档")
                .font(DesignTokens.FontToken.largeTitle)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)

            Text("选择一个来源开始采集页面。扫描结果会先进入确认流程，再生成 PDF 并保存到文档库。")
                .font(DesignTokens.FontToken.body)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 单个扫描来源入口卡片。
private struct ScanEntryCard: View {
    let entry: ScanEntry
    let isLoading: Bool
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.medium) {
                ZStack {
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium)
                        .fill(entry.tint.opacity(0.14))
                        .frame(width: 52, height: 52)

                    Image(systemName: entry.systemImage)
                        .font(.title2)
                        .foregroundStyle(entry.tint)
                }

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
                    HStack(spacing: DesignTokens.Spacing.xSmall) {
                        Text(entry.title)
                            .font(DesignTokens.FontToken.headline)
                            .foregroundStyle(DesignTokens.ColorToken.primaryText)

                        Text(entry.badgeText)
                            .font(DesignTokens.FontToken.caption.bold())
                            .foregroundStyle(entry.tint)
                            .padding(.horizontal, DesignTokens.Spacing.xSmall)
                            .padding(.vertical, DesignTokens.Spacing.xxSmall)
                            .background(entry.tint.opacity(0.12), in: Capsule())
                    }

                    Text(entry.subtitle)
                        .font(DesignTokens.FontToken.caption)
                        .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: DesignTokens.Spacing.small)

                if isLoading {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(DesignTokens.ColorToken.secondaryText)
                }
            }
            .padding(DesignTokens.Spacing.medium)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                DesignTokens.ColorToken.cardBackground,
                in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large)
            )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityHint(entry.accessibilityHint)
    }
}

/// 扫描入口页中的轻量状态消息。
private struct ScanStatusMessage: Equatable {
    enum Style: Equatable {
        case progress
        case success
        case info
        case warning
        case failure
    }

    let title: String
    let detail: String
    let style: Style

    static func progress(title: String, detail: String) -> Self {
        Self(title: title, detail: detail, style: .progress)
    }

    static func success(title: String, detail: String) -> Self {
        Self(title: title, detail: detail, style: .success)
    }

    static func info(title: String, detail: String) -> Self {
        Self(title: title, detail: detail, style: .info)
    }

    static func comingSoon(title: String, detail: String) -> Self {
        Self(title: title, detail: detail, style: .warning)
    }

    static func failure(title: String, detail: String) -> Self {
        Self(title: title, detail: detail, style: .failure)
    }
}

/// 状态消息展示卡片。
private struct ScanStatusCard: View {
    let message: ScanStatusMessage

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.small) {
            statusIcon

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxSmall) {
                Text(message.title)
                    .font(DesignTokens.FontToken.headline)
                    .foregroundStyle(DesignTokens.ColorToken.primaryText)

                Text(message.detail)
                    .font(DesignTokens.FontToken.caption)
                    .foregroundStyle(DesignTokens.ColorToken.secondaryText)
            }
        }
        .padding(DesignTokens.Spacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            message.tint.opacity(0.10),
            in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.medium)
                .stroke(message.tint.opacity(0.22), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var statusIcon: some View {
        if message.style == .progress {
            ProgressView()
        } else {
            Image(systemName: message.systemImage)
                .font(.headline)
                .foregroundStyle(message.tint)
        }
    }
}

/// 最近一次采集结果摘要。
///
/// 当前只展示页数和时间，用于证明扫描/相册入口已串到确认页；PDF 生成与保存会在 D 系列任务接入。
private struct ScanResultSummaryCard: View {
    let result: ScanCaptureResult
    let onOpenConfirmation: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.small) {
            Label("最近采集结果", systemImage: "doc.text.viewfinder")
                .font(DesignTokens.FontToken.headline)
                .foregroundStyle(DesignTokens.ColorToken.primaryText)

            LabeledContent("页数", value: "\(result.pages.count) 页")
            LabeledContent("扫描时间", value: result.capturedAt.formatted(date: .abbreviated, time: .shortened))

            Text("可继续打开缩略图确认页，检查扫描页面并按需删除或重排。")
                .font(DesignTokens.FontToken.caption)
                .foregroundStyle(DesignTokens.ColorToken.secondaryText)

            Button(action: onOpenConfirmation) {
                Label("查看确认页", systemImage: "square.grid.2x2")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(DesignTokens.Spacing.medium)
        .background(
            DesignTokens.ColorToken.cardBackground,
            in: RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.large)
        )
    }
}

private extension ScanStatusMessage {
    var systemImage: String {
        switch style {
        case .progress:
            return "clock"
        case .success:
            return "checkmark.circle.fill"
        case .info:
            return "info.circle.fill"
        case .warning:
            return "hammer.circle.fill"
        case .failure:
            return "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch style {
        case .progress, .info:
            return DesignTokens.ColorToken.accent
        case .success:
            return .green
        case .warning:
            return .orange
        case .failure:
            return .red
        }
    }
}

#if canImport(UIKit)
/// 将 SwiftUI 所在的 `UIViewController` 暴露给需要 UIKit presenter 的服务。
///
/// 副作用：在更新周期内异步回传承载控制器引用，供 VisionKit 扫描器展示系统界面。
private struct PresenterResolver: UIViewControllerRepresentable {
    let onResolve: (UIViewController) -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        DispatchQueue.main.async {
            onResolve(uiViewController)
        }
    }
}
#endif

private extension AVCaptureDevice {
    /// 将相机授权回调桥接为 async，便于扫描入口按顺序处理权限和 VisionKit 启动。
    static func requestVideoAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            requestAccess(for: .video) { isGranted in
                continuation.resume(returning: isGranted)
            }
        }
    }
}

#Preview {
    ScanView()
        .environment(\.appDependencies, .preview)
        .environmentObject(EntitlementManager())
}