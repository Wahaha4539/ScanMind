import CloudKit
import XCTest
@testable import ScanMind

/// iCloud 同步核心规则测试。
///
/// 覆盖冲突处理、标签合并和大文件提示，避免后续调整 CloudKit 映射时破坏跨设备一致性规则。
final class CloudSyncServiceTests: XCTestCase {
    func testConflictResolverUsesLatestMetadataAndMergesTags() throws {
        let localDate = try XCTUnwrap(makeDate(year: 2026, month: 4, day: 29))
        let remoteDate = try XCTUnwrap(makeDate(year: 2026, month: 4, day: 30))
        let documentID = UUID()
        let local = CloudSyncDocumentSnapshot(
            id: documentID,
            title: "本地标题",
            categoryId: "receipt",
            tagNames: ["报销", "客户A"],
            updatedAt: localDate
        )
        let remote = CloudSyncDocumentSnapshot(
            id: documentID,
            title: "远端标题",
            categoryId: "invoice",
            tagNames: ["客户A", "发票"],
            updatedAt: remoteDate
        )

        let resolution = CloudSyncConflictResolver().resolve(local: local, remote: remote)

        XCTAssertEqual(resolution.selectedSource, .remote)
        XCTAssertEqual(resolution.snapshot.title, "远端标题")
        XCTAssertEqual(resolution.snapshot.categoryId, "invoice")
        XCTAssertEqual(resolution.snapshot.tagNames, ["客户A", "发票", "报销"])
        XCTAssertTrue(resolution.didConflict)
        XCTAssertTrue(resolution.shouldUploadResolvedSnapshot)
    }

    func testConflictResolverUploadsLocalWhenLocalIsNewer() throws {
        let localDate = try XCTUnwrap(makeDate(year: 2026, month: 5, day: 1))
        let remoteDate = try XCTUnwrap(makeDate(year: 2026, month: 4, day: 30))
        let documentID = UUID()
        let local = CloudSyncDocumentSnapshot(
            id: documentID,
            title: "本地新标题",
            categoryId: "contract",
            tagNames: ["合同"],
            updatedAt: localDate
        )
        let remote = CloudSyncDocumentSnapshot(
            id: documentID,
            title: "远端旧标题",
            categoryId: "other",
            tagNames: ["归档"],
            updatedAt: remoteDate
        )

        let resolution = CloudSyncConflictResolver().resolve(local: local, remote: remote)

        XCTAssertEqual(resolution.selectedSource, .local)
        XCTAssertEqual(resolution.snapshot.title, "本地新标题")
        XCTAssertEqual(resolution.snapshot.tagNames, ["合同", "归档"])
        XCTAssertTrue(resolution.shouldUploadResolvedSnapshot)
    }

    func testLargeFileErrorMessageContainsLimit() {
        let error = CloudSyncError.fileTooLarge(
            fileName: "PDF",
            actualBytes: CloudSyncSettings.maxAssetByteSize + 1,
            maxBytes: CloudSyncSettings.maxAssetByteSize
        )

        XCTAssertTrue(error.isFileTooLarge)
        XCTAssertTrue(error.localizedDescription.contains("超过同步限制"))
    }

    func testNoAccountSnapshotCannotSyncAndShowsGuidance() {
        let snapshot = CloudSyncAccountSnapshot(
            status: .noAccount,
            message: "当前设备未登录 iCloud。请在系统设置中登录 Apple ID 后再开启同步。"
        )

        XCTAssertFalse(snapshot.canSync)
        XCTAssertEqual(snapshot.status.title, "未登录 iCloud")
        XCTAssertEqual(snapshot.status.systemImage, "icloud.slash")
        XCTAssertTrue(snapshot.message.contains("登录 Apple ID"))
    }

    @MainActor
    func testSyncStopsWithGuidanceWhenICloudAccountIsMissing() async throws {
        let suiteName = "CloudSyncServiceTests.iCloudNoAccount.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { userDefaults.removePersistentDomain(forName: suiteName) }
        userDefaults.set(true, forKey: CloudSyncSettings.isEnabledKey)

        let repository = CountingDocumentRepository()
        let service = CloudKitDocumentSyncService(
            repository: repository,
            fileStore: NoOpCloudFileStore(),
            userDefaults: userDefaults,
            accountStatusProvider: { _ in CKAccountStatus.noAccount }
        )

        let summary = await service.syncAllDocuments()

        XCTAssertEqual(summary.failedCount, 1)
        XCTAssertEqual(summary.uploadedCount, 0)
        XCTAssertEqual(summary.downloadedCount, 0)
        XCTAssertEqual(repository.fetchAllDocumentsCallCount, 0)
        XCTAssertTrue(summary.messages.contains { $0.contains("未登录 iCloud") })
    }

    /// 创建无时区歧义的测试日期。
    private func makeDate(year: Int, month: Int, day: Int) -> Date? {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.year = year
        components.month = month
        components.day = day
        return components.date
    }
}

/// 记录同步流程是否访问本地文档的仓储替身。
@MainActor
private final class CountingDocumentRepository: DocumentRepository {
    private(set) var fetchAllDocumentsCallCount = 0

    func create(_ document: ScanDocument) throws -> ScanDocument {
        document
    }

    func fetchActiveDocuments() throws -> [ScanDocument] {
        []
    }

    func fetchAllDocuments() throws -> [ScanDocument] {
        fetchAllDocumentsCallCount += 1
        return []
    }

    func fetchDocument(id: UUID) throws -> ScanDocument? {
        nil
    }

    func save() throws { }

    func findOrCreateTags(named names: [String]) throws -> [DocumentTag] {
        []
    }

    func softDelete(_ document: ScanDocument, deletedAt: Date) throws { }

    func fetchExpiredDeletedDocuments(referenceDate: Date, retentionDays: Int) throws -> [ScanDocument] {
        []
    }

    func cleanupExpiredDeletedDocuments(referenceDate: Date, retentionDays: Int) throws -> Int {
        0
    }

    func permanentlyDelete(_ document: ScanDocument) throws { }
}

/// 提供纯路径转换能力的文件存储替身，避免 iCloud 未登录测试触碰真实文件系统。
private struct NoOpCloudFileStore: FileStore {
    private let rootURL = URL(fileURLWithPath: NSTemporaryDirectory())

    func directory(for documentID: UUID, kind: DocumentFileKind) throws -> URL {
        rootURL.appendingPathComponent(documentID.uuidString).appendingPathComponent(kind.rawValue)
    }

    func save(_ data: Data, documentID: UUID, kind: DocumentFileKind, fileName: String) throws -> String {
        relativePath(documentID: documentID, kind: kind, fileName: fileName)
    }

    func copyFile(from sourceURL: URL, documentID: UUID, kind: DocumentFileKind, fileName: String) throws -> String {
        relativePath(documentID: documentID, kind: kind, fileName: fileName)
    }

    func deleteDocumentDirectory(documentID: UUID) throws { }

    func url(for relativePath: String) -> URL {
        rootURL.appendingPathComponent(relativePath)
    }

    private func relativePath(documentID: UUID, kind: DocumentFileKind, fileName: String) -> String {
        "\(documentID.uuidString)/\(kind.rawValue)/\(fileName)"
    }
}