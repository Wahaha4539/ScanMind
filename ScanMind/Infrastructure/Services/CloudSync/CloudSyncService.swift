import CloudKit
import Foundation
import SwiftData

/// iCloud/CloudKit 同步的全局配置。
///
/// 这些值同时服务于工程 entitlement、运行时容器选择和 UI 提示。容器 ID 必须与
/// `ScanMind.entitlements` 中的 `com.apple.developer.icloud-container-identifiers` 保持一致。
enum CloudSyncSettings {
    static let isEnabledKey = "cloudSyncEnabled"
    static let containerIdentifier = "iCloud.com.example.scanmind"
    static let maxAssetByteSize: Int64 = 50 * 1024 * 1024
}

/// CloudKit 账号状态的 UI 友好快照。
///
/// 不直接把 `CKAccountStatus` 暴露给界面，便于后续在无 CloudKit 平台或测试替身中复用同一展示模型。
struct CloudSyncAccountSnapshot: Equatable {
    var status: CloudSyncAccountStatus
    var message: String

    var canSync: Bool {
        status == .available
    }
}

/// CloudKit 账号状态。
enum CloudSyncAccountStatus: String, CaseIterable, Equatable {
    case available
    case noAccount
    case restricted
    case temporarilyUnavailable
    case couldNotDetermine

    var title: String {
        switch self {
        case .available:
            return "可同步"
        case .noAccount:
            return "未登录 iCloud"
        case .restricted:
            return "账号受限"
        case .temporarilyUnavailable:
            return "暂不可用"
        case .couldNotDetermine:
            return "无法确定"
        }
    }

    var systemImage: String {
        switch self {
        case .available:
            return "checkmark.icloud"
        case .noAccount:
            return "icloud.slash"
        case .restricted:
            return "lock.icloud"
        case .temporarilyUnavailable:
            return "exclamationmark.icloud"
        case .couldNotDetermine:
            return "questionmark.circle"
        }
    }
}

/// 一次同步执行的结果摘要。
///
/// 仅记录计数和非敏感提示，不包含 OCR 全文或文件内容，避免调试页和日志泄露用户文档。
struct CloudSyncSummary: Identifiable, Equatable {
    let id = UUID()
    let startedAt: Date
    var finishedAt: Date?
    var uploadedCount: Int
    var downloadedCount: Int
    var failedCount: Int
    var skippedLargeFileCount: Int
    var conflictCount: Int
    var messages: [String]

    init(startedAt: Date = Date()) {
        self.startedAt = startedAt
        uploadedCount = 0
        downloadedCount = 0
        failedCount = 0
        skippedLargeFileCount = 0
        conflictCount = 0
        messages = []
    }

    var durationText: String {
        guard let finishedAt else { return "进行中" }
        let seconds = max(0, finishedAt.timeIntervalSince(startedAt))
        return String(format: "%.1f 秒", seconds)
    }

    mutating func finish(at date: Date = Date()) {
        finishedAt = date
    }

    fileprivate mutating func record(_ outcome: CloudSyncDocumentOutcome) {
        uploadedCount += outcome.uploadedCount
        downloadedCount += outcome.downloadedCount
        failedCount += outcome.failedCount
        skippedLargeFileCount += outcome.skippedLargeFileCount
        conflictCount += outcome.conflictCount
        messages.append(contentsOf: outcome.messages)
    }
}

/// 文档云同步服务协议。
///
/// 当前实现使用 CloudKit 私有数据库；协议边界便于后续替换为 SwiftData 原生 CloudKit 或测试替身。
@MainActor
protocol CloudSyncService {
    func accountStatus() async -> CloudSyncAccountSnapshot
    func syncAllDocuments() async -> CloudSyncSummary
    func retryFailedDocuments() async -> CloudSyncSummary
}

/// 基于 CloudKit 私有数据库的文档同步服务。
///
/// SwiftData 仍是本地权威数据源；CloudKit 负责跨设备传输元数据、OCR 文本、PDF 和缩略图资源。
@MainActor
final class CloudKitDocumentSyncService: CloudSyncService {
    private let repository: DocumentRepository
    private let fileStore: FileStore
    private let container: CKContainer
    private let privateDatabase: CKDatabase
    private let retryPolicy: CloudSyncRetryPolicy
    private let fileManager: FileManager
    private let userDefaults: UserDefaults
    private let accountStatusProvider: (CKContainer) async throws -> CKAccountStatus

    /// 创建 CloudKit 同步服务。
    ///
    /// - Parameters:
    ///   - repository: SwiftData 文档仓储，用于读取和保存本地同步状态。
    ///   - fileStore: 本地文件存储，用于解析 PDF/缩略图路径和接收 CKAsset 下载文件。
    ///   - container: CloudKit 容器，默认使用工程配置的 ScanMind 容器。
    ///   - retryPolicy: 网络失败重试策略。
    ///   - fileManager: 文件系统访问器，测试时可替换。
    ///   - userDefaults: iCloud 同步开关存储。
    ///   - accountStatusProvider: CloudKit 账号状态读取器，测试时可替换为未登录、受限等状态。
    init(
        repository: DocumentRepository,
        fileStore: FileStore,
        container: CKContainer = CKContainer(identifier: CloudSyncSettings.containerIdentifier),
        retryPolicy: CloudSyncRetryPolicy = CloudSyncRetryPolicy(),
        fileManager: FileManager = .default,
        userDefaults: UserDefaults = .standard,
        accountStatusProvider: ((CKContainer) async throws -> CKAccountStatus)? = nil
    ) {
        self.repository = repository
        self.fileStore = fileStore
        self.container = container
        privateDatabase = container.privateCloudDatabase
        self.retryPolicy = retryPolicy
        self.fileManager = fileManager
        self.userDefaults = userDefaults
        self.accountStatusProvider = accountStatusProvider ?? Self.defaultAccountStatusProvider
    }

    func accountStatus() async -> CloudSyncAccountSnapshot {
        do {
            let status = try await cloudKitAccountStatus()
            return CloudSyncAccountSnapshot(status: CloudSyncAccountStatus(status), message: message(for: status))
        } catch {
            let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
            return CloudSyncAccountSnapshot(
                status: .couldNotDetermine,
                message: "无法检查 iCloud 账号状态：\(safeDetail)"
            )
        }
    }

    /// 同步全部本地文档与云端记录。
    ///
    /// 副作用：读取 CloudKit 私有数据库，上传本地变更，下载远端新增记录，并更新本地 `syncStatus`。
    func syncAllDocuments() async -> CloudSyncSummary {
        await syncDocuments { try repository.fetchAllDocuments() }
    }

    /// 只重试失败或待上传文档。
    ///
    /// 该方法用于 Debug 页的“重试失败”入口，避免每次都扫描全量文档。
    func retryFailedDocuments() async -> CloudSyncSummary {
        await syncDocuments {
            try repository.fetchAllDocuments().filter { document in
                document.syncStatus == .failed || document.syncStatus == .pendingUpload
            }
        }
    }

    /// 通用同步入口，调用方通过闭包决定要处理的本地文档集合。
    private func syncDocuments(localDocumentProvider: () throws -> [ScanDocument]) async -> CloudSyncSummary {
        var summary = CloudSyncSummary()
        guard userDefaults.bool(forKey: CloudSyncSettings.isEnabledKey) else {
            summary.messages.append("iCloud 同步开关未开启。")
            summary.finish()
            return summary
        }

        let account = await accountStatus()
        guard account.canSync else {
            summary.failedCount += 1
            summary.messages.append(account.message)
            summary.finish()
            return summary
        }

        do {
            let remoteRecords = try await retryPolicy.run { try await self.fetchRemoteRecords() }
            let remoteRecordsByID = Dictionary(uniqueKeysWithValues: remoteRecords.compactMap { record in
                CloudSyncRecordMapper.documentID(from: record).map { ($0, record) }
            })
            let localDocuments = try localDocumentProvider()
            let localDocumentIDs = Set(localDocuments.map(\.id))

            // 先导入本机不存在的云端记录，再处理本地记录；这样不会把刚下载的文档误判为待上传。
            for remoteRecord in remoteRecords {
                guard let documentID = CloudSyncRecordMapper.documentID(from: remoteRecord),
                      !localDocumentIDs.contains(documentID)
                else { continue }

                do {
                    summary.record(try importRemoteDocument(from: remoteRecord))
                } catch {
                    let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
                    summary.record(.failure("下载云端文档失败：\(safeDetail)"))
                }
            }

            for document in localDocuments {
                do {
                    if let remoteRecord = remoteRecordsByID[document.id] {
                        let outcome = try await syncExisting(document: document, remoteRecord: remoteRecord)
                        summary.record(outcome)
                    } else {
                        let outcome = try await upload(document: document, existingRecord: nil)
                        summary.record(outcome)
                    }
                } catch let error as CloudSyncError {
                    mark(document: document, as: .failed)
                    let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
                    summary.record(.failure("“\(document.title)”同步失败：\(safeDetail)", skippedLargeFile: error.isFileTooLarge))
                } catch {
                    mark(document: document, as: .failed)
                    let safeDetail = AppLogSanitizer.redacted(error.localizedDescription)
                    summary.record(.failure("“\(document.title)”同步失败：\(safeDetail)"))
                }
            }

            try repository.save()
        } catch {
            let safeError = AppLogSanitizer.redacted(error.localizedDescription)
            summary.failedCount += 1
            summary.messages.append("同步准备失败：\(safeError)")
            AppLogger.sync.error("云同步准备失败：\(safeError, privacy: .public)")
        }

        summary.finish()
        return summary
    }

    /// 同步一份本地和远端都存在的文档。
    private func syncExisting(document: ScanDocument, remoteRecord: CKRecord) async throws -> CloudSyncDocumentOutcome {
        let localSnapshot = CloudSyncDocumentSnapshot(document: document)
        let remoteSnapshot = try CloudSyncRecordMapper.snapshot(from: remoteRecord)
        let resolution = CloudSyncConflictResolver().resolve(local: localSnapshot, remote: remoteSnapshot)
        var outcome = CloudSyncDocumentOutcome()

        if resolution.didConflict {
            outcome.conflictCount = 1
            outcome.messages.append("“\(document.title)”已按更新时间解决冲突，并合并标签。")
        }

        let didApplyRemoteMetadata = try apply(resolution.snapshot, to: document)
        let shouldPreferRemoteAssets = resolution.selectedSource == .remote
        let didCopyAssets = try copyRemoteAssetsIfNeeded(from: remoteRecord, to: document, preferRemote: shouldPreferRemoteAssets)

        if resolution.shouldUploadResolvedSnapshot {
            let uploadOutcome = try await upload(document: document, existingRecord: remoteRecord)
            outcome.uploadedCount += uploadOutcome.uploadedCount
            outcome.messages.append(contentsOf: uploadOutcome.messages)
        } else {
            mark(document: document, as: .synced)
            if didApplyRemoteMetadata || didCopyAssets {
                outcome.downloadedCount += 1
            }
        }

        return outcome
    }

    /// 上传单份文档到 CloudKit。
    private func upload(document: ScanDocument, existingRecord: CKRecord?) async throws -> CloudSyncDocumentOutcome {
        mark(document: document, as: .syncing)
        try repository.save()

        try validateAssetSizes(for: document)
        let record = try makeRecord(for: document, existingRecord: existingRecord)
        _ = try await retryPolicy.run { try await self.save(record: record) }
        mark(document: document, as: .synced)

        AppLogger.sync.info("云同步上传完成，documentID: \(document.id.uuidString, privacy: .public)")
        return .uploaded
    }

    /// 从 CloudKit 导入本机不存在的文档。
    private func importRemoteDocument(from record: CKRecord) throws -> CloudSyncDocumentOutcome {
        var snapshot = try CloudSyncRecordMapper.snapshot(from: record)
        snapshot.localPDFPath = try copyAsset(
            from: record,
            key: CloudSyncRecordKeys.pdfAsset,
            documentID: snapshot.id,
            kind: .pdf,
            fileName: "document.pdf"
        )
        snapshot.thumbnailPath = try copyAsset(
            from: record,
            key: CloudSyncRecordKeys.thumbnailAsset,
            documentID: snapshot.id,
            kind: .thumb,
            fileName: "thumbnail.jpg"
        )

        let tags = try repository.findOrCreateTags(named: snapshot.tagNames)
        let document = ScanDocument(
            id: snapshot.id,
            title: snapshot.title,
            source: DocumentSource(rawValue: snapshot.sourceRaw) ?? .fileImport,
            categoryId: snapshot.categoryId,
            status: DocumentStatus(rawValue: snapshot.statusRaw) ?? .completed,
            syncStatus: .synced,
            createdAt: snapshot.createdAt,
            updatedAt: snapshot.updatedAt,
            documentDate: snapshot.documentDate,
            ocrText: snapshot.ocrText,
            notes: snapshot.notes,
            summary: snapshot.summary,
            isStarred: snapshot.isStarred,
            isDeleted: snapshot.isDeleted,
            deletedAt: snapshot.deletedAt,
            localPDFPath: snapshot.localPDFPath,
            thumbnailPath: snapshot.thumbnailPath,
            tags: tags
        )

        for tag in tags {
            tag.usageCount += 1
        }
        try repository.create(document)
        AppLogger.sync.info("云同步下载完成，documentID: \(document.id.uuidString, privacy: .public)")
        return .downloaded
    }

    /// 将冲突解决后的快照写入本地文档，返回是否发生字段变更。
    private func apply(_ snapshot: CloudSyncDocumentSnapshot, to document: ScanDocument) throws -> Bool {
        var didChange = false
        didChange = assignIfNeeded(\ScanDocument.title, snapshot.title, on: document) || didChange
        didChange = assignIfNeeded(\ScanDocument.categoryId, snapshot.categoryId, on: document) || didChange
        didChange = assignIfNeeded(\ScanDocument.statusRaw, snapshot.statusRaw, on: document) || didChange
        didChange = assignIfNeeded(\ScanDocument.sourceRaw, snapshot.sourceRaw, on: document) || didChange
        didChange = assignIfNeeded(\ScanDocument.ocrText, snapshot.ocrText, on: document) || didChange
        didChange = assignIfNeeded(\ScanDocument.notes, snapshot.notes, on: document) || didChange
        didChange = assignIfNeeded(\ScanDocument.summary, snapshot.summary, on: document) || didChange
        didChange = assignIfNeeded(\ScanDocument.isStarred, snapshot.isStarred, on: document) || didChange
        didChange = assignIfNeeded(\ScanDocument.isDeleted, snapshot.isDeleted, on: document) || didChange
        didChange = assignIfNeeded(\ScanDocument.deletedAt, snapshot.deletedAt, on: document) || didChange
        didChange = assignIfNeeded(\ScanDocument.documentDate, snapshot.documentDate, on: document) || didChange
        didChange = assignIfNeeded(\ScanDocument.updatedAt, snapshot.updatedAt, on: document) || didChange

        let oldTags = document.tags
        let newTags = try repository.findOrCreateTags(named: snapshot.tagNames)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if Set(oldTags.map(\.id)) != Set(newTags.map(\.id)) {
            document.tags = newTags
            updateTagUsageCounts(from: oldTags, to: newTags)
            didChange = true
        }

        return didChange
    }

    /// 只在值变化时赋值，避免无意义地触发 SwiftData 变更跟踪。
    private func assignIfNeeded<Value: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<ScanDocument, Value>,
        _ value: Value,
        on document: ScanDocument
    ) -> Bool {
        guard document[keyPath: keyPath] != value else { return false }
        document[keyPath: keyPath] = value
        return true
    }

    /// 合并远端资产到本地文件目录。
    private func copyRemoteAssetsIfNeeded(from record: CKRecord, to document: ScanDocument, preferRemote: Bool) throws -> Bool {
        var didChange = false
        if preferRemote || !localFileExists(relativePath: document.localPDFPath) {
            if let path = try copyAsset(from: record, key: CloudSyncRecordKeys.pdfAsset, documentID: document.id, kind: .pdf, fileName: "document.pdf"),
               path != document.localPDFPath {
                document.localPDFPath = path
                didChange = true
            }
        }

        if preferRemote || !localFileExists(relativePath: document.thumbnailPath) {
            if let path = try copyAsset(
                from: record,
                key: CloudSyncRecordKeys.thumbnailAsset,
                documentID: document.id,
                kind: .thumb,
                fileName: "thumbnail.jpg"
            ),
               path != document.thumbnailPath {
                document.thumbnailPath = path
                didChange = true
            }
        }
        return didChange
    }

    /// 创建或更新 CloudKit 记录。
    private func makeRecord(for document: ScanDocument, existingRecord: CKRecord?) throws -> CKRecord {
        let record = existingRecord ?? CKRecord(
            recordType: CloudSyncRecordKeys.recordType,
            recordID: CKRecord.ID(recordName: document.id.uuidString)
        )
        let snapshot = CloudSyncDocumentSnapshot(document: document)
        CloudSyncRecordMapper.apply(snapshot, to: record)
        try attachAssetIfPossible(document.localPDFPath, to: record, key: CloudSyncRecordKeys.pdfAsset)
        try attachAssetIfPossible(document.thumbnailPath, to: record, key: CloudSyncRecordKeys.thumbnailAsset)
        return record
    }

    /// 附加本地文件为 CKAsset；文件不存在时保留已有云端资产，避免一次元数据同步误删历史文件。
    private func attachAssetIfPossible(_ relativePath: String?, to record: CKRecord, key: String) throws {
        guard let relativePath, !relativePath.isEmpty else { return }
        let fileURL = fileStore.url(for: relativePath)
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        record[key] = CKAsset(fileURL: fileURL)
    }

    /// 校验资产大小，避免把超大 PDF 推入 CloudKit 造成长时间失败。
    private func validateAssetSizes(for document: ScanDocument) throws {
        try validateFileSize(relativePath: document.localPDFPath, displayName: "PDF")
        try validateFileSize(relativePath: document.thumbnailPath, displayName: "缩略图")
    }

    private func validateFileSize(relativePath: String?, displayName: String) throws {
        guard let relativePath, !relativePath.isEmpty else { return }
        let fileURL = fileStore.url(for: relativePath)
        guard let fileSize = fileSize(at: fileURL), fileSize > CloudSyncSettings.maxAssetByteSize else { return }
        throw CloudSyncError.fileTooLarge(
            fileName: displayName,
            actualBytes: fileSize,
            maxBytes: CloudSyncSettings.maxAssetByteSize
        )
    }

    private func copyAsset(
        from record: CKRecord,
        key: String,
        documentID: UUID,
        kind: DocumentFileKind,
        fileName: String
    ) throws -> String? {
        guard let asset = record[key] as? CKAsset, let sourceURL = asset.fileURL else { return nil }
        return try fileStore.copyFile(from: sourceURL, documentID: documentID, kind: kind, fileName: fileName)
    }

    private func updateTagUsageCounts(from oldTags: [DocumentTag], to newTags: [DocumentTag]) {
        let oldTagIDs = Set(oldTags.map(\.id))
        let newTagIDs = Set(newTags.map(\.id))

        for tag in oldTags where !newTagIDs.contains(tag.id) {
            tag.usageCount = max(0, tag.usageCount - 1)
        }
        for tag in newTags where !oldTagIDs.contains(tag.id) {
            tag.usageCount += 1
        }
    }

    private func mark(document: ScanDocument, as status: DocumentSyncStatus) {
        document.syncStatus = status
    }

    private func localFileExists(relativePath: String?) -> Bool {
        guard let relativePath, !relativePath.isEmpty else { return false }
        return fileManager.fileExists(atPath: fileStore.url(for: relativePath).path)
    }

    private func fileSize(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize else {
            return nil
        }
        return Int64(size)
    }

    /// 使用回调 API 包装账号状态，避免依赖具体 SDK 的 async 重载可用性。
    private func cloudKitAccountStatus() async throws -> CKAccountStatus {
        try await accountStatusProvider(container)
    }

    /// 使用 CloudKit 回调 API 读取账号状态，避免依赖具体 SDK 的 async 重载可用性。
    private static func defaultAccountStatusProvider(_ container: CKContainer) async throws -> CKAccountStatus {
        try await withCheckedThrowingContinuation { continuation in
            container.accountStatus { status, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: status)
                }
            }
        }
    }

    /// 拉取私有数据库中的文档记录。
    private func fetchRemoteRecords() async throws -> [CKRecord] {
        let query = CKQuery(recordType: CloudSyncRecordKeys.recordType, predicate: NSPredicate(value: true))
        query.sortDescriptors = [NSSortDescriptor(key: CloudSyncRecordKeys.updatedAt, ascending: false)]

        return try await withCheckedThrowingContinuation { continuation in
            privateDatabase.perform(query, inZoneWith: nil) { records, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: records ?? [])
                }
            }
        }
    }

    /// 保存单条 CloudKit 记录。
    private func save(record: CKRecord) async throws -> CKRecord {
        try await withCheckedThrowingContinuation { continuation in
            privateDatabase.save(record) { savedRecord, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let savedRecord {
                    continuation.resume(returning: savedRecord)
                } else {
                    continuation.resume(throwing: CloudSyncError.missingSavedRecord)
                }
            }
        }
    }

    private func message(for status: CKAccountStatus) -> String {
        switch status {
        case .available:
            return "iCloud 已登录，可以同步到私有 CloudKit 数据库。"
        case .noAccount:
            return "当前设备未登录 iCloud。请在系统设置中登录 Apple ID 后再开启同步。"
        case .restricted:
            return "iCloud 账号受系统或家长控制限制，暂时无法同步。"
        case .temporarilyUnavailable:
            return "iCloud 服务暂时不可用，请稍后重试。"
        case .couldNotDetermine:
            return "暂时无法确定 iCloud 状态，请检查网络或稍后重试。"
        @unknown default:
            return "遇到未知 iCloud 状态，请稍后重试。"
        }
    }
}

private extension CloudSyncAccountStatus {
    init(_ status: CKAccountStatus) {
        switch status {
        case .available:
            self = .available
        case .noAccount:
            self = .noAccount
        case .restricted:
            self = .restricted
        case .temporarilyUnavailable:
            self = .temporarilyUnavailable
        case .couldNotDetermine:
            self = .couldNotDetermine
        @unknown default:
            self = .couldNotDetermine
        }
    }
}

/// 本地文档的云同步快照。
///
/// 冲突处理和 CloudKit 字段映射都围绕该值类型运行，避免直接在规则判断中修改 SwiftData 对象。
struct CloudSyncDocumentSnapshot: Equatable {
    var id: UUID
    var title: String
    var categoryId: String
    var tagNames: [String]
    var ocrText: String
    var notes: String?
    var summary: String?
    var isStarred: Bool
    var isDeleted: Bool
    var deletedAt: Date?
    var localPDFPath: String?
    var thumbnailPath: String?
    var documentDate: Date?
    var createdAt: Date
    var updatedAt: Date
    var sourceRaw: String
    var statusRaw: String

    init(
        id: UUID = UUID(),
        title: String,
        categoryId: String,
        tagNames: [String],
        ocrText: String = "",
        notes: String? = nil,
        summary: String? = nil,
        isStarred: Bool = false,
        isDeleted: Bool = false,
        deletedAt: Date? = nil,
        localPDFPath: String? = nil,
        thumbnailPath: String? = nil,
        documentDate: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        sourceRaw: String = DocumentSource.fileImport.rawValue,
        statusRaw: String = DocumentStatus.completed.rawValue
    ) {
        self.id = id
        self.title = title
        self.categoryId = categoryId
        self.tagNames = CloudSyncTagCoder.normalized(tagNames)
        self.ocrText = ocrText
        self.notes = notes
        self.summary = summary
        self.isStarred = isStarred
        self.isDeleted = isDeleted
        self.deletedAt = deletedAt
        self.localPDFPath = localPDFPath
        self.thumbnailPath = thumbnailPath
        self.documentDate = documentDate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.sourceRaw = sourceRaw
        self.statusRaw = statusRaw
    }

    init(document: ScanDocument) {
        self.init(
            id: document.id,
            title: document.title,
            categoryId: document.categoryId,
            tagNames: document.tagNames,
            ocrText: document.ocrText,
            notes: document.notes,
            summary: document.summary,
            isStarred: document.isStarred,
            isDeleted: document.isDeleted,
            deletedAt: document.deletedAt,
            localPDFPath: document.localPDFPath,
            thumbnailPath: document.thumbnailPath,
            documentDate: document.documentDate,
            createdAt: document.createdAt,
            updatedAt: document.updatedAt,
            sourceRaw: document.sourceRaw,
            statusRaw: document.statusRaw
        )
    }
}

/// 冲突解决结果。
struct CloudSyncConflictResolution: Equatable {
    var snapshot: CloudSyncDocumentSnapshot
    var selectedSource: CloudSyncConflictSource
    var didConflict: Bool
    var shouldUploadResolvedSnapshot: Bool
}

/// 冲突解决时最终采用元数据的来源。
enum CloudSyncConflictSource: Equatable {
    case local
    case remote
}

/// 文档冲突处理器。
///
/// 规则：标题、分类、OCR、删除状态等元数据采用 `updatedAt` 较新的版本；标签始终做去重合并，避免任一设备的标签丢失。
struct CloudSyncConflictResolver {
    func resolve(local: CloudSyncDocumentSnapshot, remote: CloudSyncDocumentSnapshot) -> CloudSyncConflictResolution {
        let localWins = local.updatedAt >= remote.updatedAt
        var resolved = localWins ? local : remote
        let mergedTags = mergedTagNames(primary: resolved.tagNames, secondary: localWins ? remote.tagNames : local.tagNames)
        resolved.tagNames = mergedTags

        let localTagSet = Set(CloudSyncTagCoder.normalized(local.tagNames).map { $0.lowercased() })
        let remoteTagSet = Set(CloudSyncTagCoder.normalized(remote.tagNames).map { $0.lowercased() })
        let resolvedTagSet = Set(mergedTags.map { $0.lowercased() })
        let didConflict = local.updatedAt != remote.updatedAt || localTagSet != remoteTagSet

        return CloudSyncConflictResolution(
            snapshot: resolved,
            selectedSource: localWins ? .local : .remote,
            didConflict: didConflict,
            shouldUploadResolvedSnapshot: localWins || resolvedTagSet != remoteTagSet
        )
    }

    /// 合并标签时优先保留获胜版本的顺序，再补充另一端独有标签。
    private func mergedTagNames(primary: [String], secondary: [String]) -> [String] {
        CloudSyncTagCoder.normalized(primary + secondary)
    }
}

/// CloudKit 记录字段名。
private enum CloudSyncRecordKeys {
    static let recordType = "ScanDocument"
    static let documentID = "documentID"
    static let title = "title"
    static let categoryId = "categoryId"
    static let tagNamesJSON = "tagNamesJSON"
    static let ocrText = "ocrText"
    static let notes = "notes"
    static let summary = "summary"
    static let isStarred = "isStarred"
    static let isDeleted = "isDeleted"
    static let deletedAt = "deletedAt"
    static let documentDate = "documentDate"
    static let createdAt = "createdAt"
    static let updatedAt = "updatedAt"
    static let sourceRaw = "sourceRaw"
    static let statusRaw = "statusRaw"
    static let pdfAsset = "pdfAsset"
    static let thumbnailAsset = "thumbnailAsset"
}

/// CloudKit 记录和值类型快照之间的转换器。
private enum CloudSyncRecordMapper {
    static func documentID(from record: CKRecord) -> UUID? {
        if let rawID = record[CloudSyncRecordKeys.documentID] as? String {
            return UUID(uuidString: rawID)
        }
        return UUID(uuidString: record.recordID.recordName)
    }

    static func snapshot(from record: CKRecord) throws -> CloudSyncDocumentSnapshot {
        guard let documentID = documentID(from: record) else {
            throw CloudSyncError.invalidRecordID(record.recordID.recordName)
        }

        return CloudSyncDocumentSnapshot(
            id: documentID,
            title: string(from: record, key: CloudSyncRecordKeys.title) ?? "未命名文档",
            categoryId: string(from: record, key: CloudSyncRecordKeys.categoryId) ?? DocumentCategoryCatalog.fallbackCategoryID,
            tagNames: CloudSyncTagCoder.decode(string(from: record, key: CloudSyncRecordKeys.tagNamesJSON)),
            ocrText: string(from: record, key: CloudSyncRecordKeys.ocrText) ?? "",
            notes: string(from: record, key: CloudSyncRecordKeys.notes),
            summary: string(from: record, key: CloudSyncRecordKeys.summary),
            isStarred: bool(from: record, key: CloudSyncRecordKeys.isStarred),
            isDeleted: bool(from: record, key: CloudSyncRecordKeys.isDeleted),
            deletedAt: date(from: record, key: CloudSyncRecordKeys.deletedAt),
            documentDate: date(from: record, key: CloudSyncRecordKeys.documentDate),
            createdAt: date(from: record, key: CloudSyncRecordKeys.createdAt) ?? record.creationDate ?? Date(),
            updatedAt: date(from: record, key: CloudSyncRecordKeys.updatedAt) ?? record.modificationDate ?? Date(),
            sourceRaw: string(from: record, key: CloudSyncRecordKeys.sourceRaw) ?? DocumentSource.fileImport.rawValue,
            statusRaw: string(from: record, key: CloudSyncRecordKeys.statusRaw) ?? DocumentStatus.completed.rawValue
        )
    }

    static func apply(_ snapshot: CloudSyncDocumentSnapshot, to record: CKRecord) {
        set(snapshot.id.uuidString, for: CloudSyncRecordKeys.documentID, on: record)
        set(snapshot.title, for: CloudSyncRecordKeys.title, on: record)
        set(snapshot.categoryId, for: CloudSyncRecordKeys.categoryId, on: record)
        set(CloudSyncTagCoder.encode(snapshot.tagNames), for: CloudSyncRecordKeys.tagNamesJSON, on: record)
        set(snapshot.ocrText, for: CloudSyncRecordKeys.ocrText, on: record)
        set(snapshot.notes, for: CloudSyncRecordKeys.notes, on: record)
        set(snapshot.summary, for: CloudSyncRecordKeys.summary, on: record)
        record[CloudSyncRecordKeys.isStarred] = NSNumber(value: snapshot.isStarred)
        record[CloudSyncRecordKeys.isDeleted] = NSNumber(value: snapshot.isDeleted)
        set(snapshot.deletedAt, for: CloudSyncRecordKeys.deletedAt, on: record)
        set(snapshot.documentDate, for: CloudSyncRecordKeys.documentDate, on: record)
        set(snapshot.createdAt, for: CloudSyncRecordKeys.createdAt, on: record)
        set(snapshot.updatedAt, for: CloudSyncRecordKeys.updatedAt, on: record)
        set(snapshot.sourceRaw, for: CloudSyncRecordKeys.sourceRaw, on: record)
        set(snapshot.statusRaw, for: CloudSyncRecordKeys.statusRaw, on: record)
    }

    private static func string(from record: CKRecord, key: String) -> String? {
        record[key] as? String
    }

    private static func bool(from record: CKRecord, key: String) -> Bool {
        (record[key] as? NSNumber)?.boolValue ?? false
    }

    private static func date(from record: CKRecord, key: String) -> Date? {
        record[key] as? Date
    }

    private static func set(_ value: String?, for key: String, on record: CKRecord) {
        if let value, !value.isEmpty {
            record[key] = value as NSString
        } else {
            record[key] = nil
        }
    }

    private static func set(_ value: Date?, for key: String, on record: CKRecord) {
        if let value {
            record[key] = value as NSDate
        } else {
            record[key] = nil
        }
    }
}

/// 标签 JSON 编解码器。
///
/// CloudKit 字段对数组类型支持有限且不利于后续兼容，MVP 先用 JSON 字符串保存标签名快照。
private enum CloudSyncTagCoder {
    static func encode(_ names: [String]) -> String {
        let normalizedNames = normalized(names)
        guard let data = try? JSONEncoder().encode(normalizedNames),
              let json = String(data: data, encoding: .utf8)
        else { return "[]" }
        return json
    }

    static func decode(_ json: String?) -> [String] {
        guard let json, let data = json.data(using: .utf8),
              let names = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return normalized(names)
    }

    /// 去除空白和重复标签，避免冲突合并后出现大小写不同的重复项。
    static func normalized(_ names: [String]) -> [String] {
        var seen: Set<String> = []
        return names.compactMap { rawName in
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }

            let key = name.lowercased()
            guard !seen.contains(key) else { return nil }
            seen.insert(key)
            return name
        }
    }
}

/// CloudKit 网络重试策略。
///
/// 只重试 CloudKit 明确可恢复的网络/限流错误；数据错误和权限错误会立即返回，避免无意义循环。
struct CloudSyncRetryPolicy {
    var maxAttempts: Int = 3
    var baseDelaySeconds: TimeInterval = 0.6

    func run<T>(_ operation: () async throws -> T) async throws -> T {
        var attempt = 1
        while true {
            do {
                return try await operation()
            } catch {
                guard attempt < maxAttempts, isRetryable(error) else { throw error }
                try await Task.sleep(nanoseconds: retryDelayNanoseconds(for: error, attempt: attempt))
                attempt += 1
            }
        }
    }

    private func isRetryable(_ error: Error) -> Bool {
        guard let cloudKitError = error as? CKError else { return false }
        switch cloudKitError.code {
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited,
             .zoneBusy, .serverResponseLost, .internalError:
            return true
        default:
            return false
        }
    }

    private func retryDelayNanoseconds(for error: Error, attempt: Int) -> UInt64 {
        if let cloudKitError = error as? CKError,
           let retryAfter = cloudKitError.userInfo[CKErrorRetryAfterKey] as? TimeInterval {
            return UInt64(max(0, retryAfter) * 1_000_000_000)
        }

        let exponentialDelay = baseDelaySeconds * pow(2, Double(attempt - 1))
        return UInt64(exponentialDelay * 1_000_000_000)
    }
}

/// 单份文档同步的内部结果。
fileprivate struct CloudSyncDocumentOutcome {
    var uploadedCount = 0
    var downloadedCount = 0
    var failedCount = 0
    var skippedLargeFileCount = 0
    var conflictCount = 0
    var messages: [String] = []

    static let uploaded = CloudSyncDocumentOutcome(uploadedCount: 1)
    static let downloaded = CloudSyncDocumentOutcome(downloadedCount: 1)

    static func failure(_ message: String, skippedLargeFile: Bool = false) -> CloudSyncDocumentOutcome {
        CloudSyncDocumentOutcome(
            failedCount: 1,
            skippedLargeFileCount: skippedLargeFile ? 1 : 0,
            messages: [message]
        )
    }
}

/// 云同步错误。
enum CloudSyncError: LocalizedError, Equatable {
    case invalidRecordID(String)
    case missingSavedRecord
    case fileTooLarge(fileName: String, actualBytes: Int64, maxBytes: Int64)

    var errorDescription: String? {
        switch self {
        case let .invalidRecordID(recordName):
            return "云端记录 ID 无效：\(recordName)"
        case .missingSavedRecord:
            return "CloudKit 未返回保存后的记录。"
        case let .fileTooLarge(fileName, actualBytes, maxBytes):
            return "\(fileName) 文件过大（\(Self.formatBytes(actualBytes))），超过同步限制 \(Self.formatBytes(maxBytes))。"
        }
    }

    var isFileTooLarge: Bool {
        if case .fileTooLarge = self { return true }
        return false
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
