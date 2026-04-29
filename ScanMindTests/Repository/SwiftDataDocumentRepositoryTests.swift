import SwiftData
import XCTest
@testable import ScanMind

/// `SwiftDataDocumentRepository` 的内存库 CRUD 测试。
///
/// 使用 SwiftData 内存容器避免污染真实应用数据，覆盖新增、查询、更新、软删除和过期清理流程。
@MainActor
final class SwiftDataDocumentRepositoryTests: XCTestCase {
    func testCreateFetchAndSaveDocument() throws {
        let (_, repository) = try makeRepository()
        let document = ScanDocument(
            title: "测试文档",
            source: .camera,
            categoryId: "receipt"
        )

        try repository.create(document)

        let activeDocuments = try repository.fetchActiveDocuments()
        XCTAssertEqual(activeDocuments.count, 1)
        XCTAssertEqual(activeDocuments.first?.id, document.id)
        XCTAssertEqual(activeDocuments.first?.categoryId, "receipt")

        document.title = "更新后的文档"
        try repository.save()

        let fetchedDocument = try XCTUnwrap(repository.fetchDocument(id: document.id))
        XCTAssertEqual(fetchedDocument.title, "更新后的文档")
    }

    func testSoftDeleteHidesDocumentAndCleanupRemovesExpiredRecord() throws {
        let (_, repository) = try makeRepository()
        let document = ScanDocument(title: "待删除文档", source: .fileImport)
        try repository.create(document)

        let deletedAt = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        try repository.softDelete(document, deletedAt: deletedAt)

        XCTAssertTrue(try repository.fetchActiveDocuments().isEmpty)
        XCTAssertTrue(document.isDeleted)
        XCTAssertEqual(document.deletedAt, deletedAt)

        let referenceDate = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 2, day: 1)))
        let expiredDocuments = try repository.fetchExpiredDeletedDocuments(
            referenceDate: referenceDate,
            retentionDays: 30
        )
        XCTAssertEqual(expiredDocuments.map(\.id), [document.id])

        let cleanupCount = try repository.cleanupExpiredDeletedDocuments(
            referenceDate: referenceDate,
            retentionDays: 30
        )
        XCTAssertEqual(cleanupCount, 1)
        XCTAssertNil(try repository.fetchDocument(id: document.id))
    }

    /// 创建每个测试独立使用的内存仓储。
    ///
    /// - Returns: 容器和仓储。测试方法需持有容器，保证内存存储在断言期间不被释放。
    private func makeRepository() throws -> (ModelContainer, SwiftDataDocumentRepository) {
        let container = try SwiftDataStoreFactory.makeModelContainer(inMemory: true)
        let repository = SwiftDataDocumentRepository(modelContext: container.mainContext)
        return (container, repository)
    }
}