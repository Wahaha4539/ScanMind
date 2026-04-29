import CloudKit
import XCTest
@testable import ScanMind

/// 内存泄漏冒烟测试。
///
/// 真正的泄漏定位仍需 Instruments；这里覆盖最容易引入后台任务或系统服务闭包引用的核心管理对象，
/// 确保未启动长生命周期任务时对象可以被 ARC 正常释放。
final class MemoryLeakSmokeTests: XCTestCase {
    @MainActor
    func testEntitlementManagerCanBeReleased() {
        weak var weakManager: EntitlementManager?
        var manager: EntitlementManager? = EntitlementManager()
        weakManager = manager

        manager = nil

        XCTAssertNil(weakManager)
    }

    @MainActor
    func testCloudSyncServiceCanBeReleasedBeforeSyncStarts() {
        weak var weakService: CloudKitDocumentSyncService?
        var service: CloudKitDocumentSyncService? = CloudKitDocumentSyncService(
            repository: MemoryLeakDocumentRepository(),
            fileStore: MemoryLeakFileStore(),
            accountStatusProvider: { _ in CKAccountStatus.noAccount }
        )
        weakService = service

        service = nil

        XCTAssertNil(weakService)
    }
}

/// 内存泄漏测试使用的空仓储。
@MainActor
private final class MemoryLeakDocumentRepository: DocumentRepository {
    func create(_ document: ScanDocument) throws -> ScanDocument { document }
    func fetchActiveDocuments() throws -> [ScanDocument] { [] }
    func fetchAllDocuments() throws -> [ScanDocument] { [] }
    func fetchDocument(id: UUID) throws -> ScanDocument? { nil }
    func save() throws { }
    func findOrCreateTags(named names: [String]) throws -> [DocumentTag] { [] }
    func softDelete(_ document: ScanDocument, deletedAt: Date) throws { }
    func fetchExpiredDeletedDocuments(referenceDate: Date, retentionDays: Int) throws -> [ScanDocument] { [] }
    func cleanupExpiredDeletedDocuments(referenceDate: Date, retentionDays: Int) throws -> Int { 0 }
    func permanentlyDelete(_ document: ScanDocument) throws { }
}

/// 内存泄漏测试使用的空文件存储。
private struct MemoryLeakFileStore: FileStore {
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

    /// 生成符合 FileStore 约定的相对路径，避免测试触碰真实用户目录。
    private func relativePath(documentID: UUID, kind: DocumentFileKind, fileName: String) -> String {
        "\(documentID.uuidString)/\(kind.rawValue)/\(fileName)"
    }
}