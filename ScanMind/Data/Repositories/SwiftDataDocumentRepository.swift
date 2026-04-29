import Foundation
import SwiftData

/// 基于 SwiftData 的文档仓储实现。
///
/// 持有调用方传入的 `ModelContext`，负责执行文档 CRUD 与软删除状态更新。
/// 该类型不处理文件删除，文件回滚与清理交给 FileStore/UseCase 组合完成。
@MainActor
final class SwiftDataDocumentRepository: DocumentRepository {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    @discardableResult
    func create(_ document: ScanDocument) throws -> ScanDocument {
        modelContext.insert(document)
        do {
            try modelContext.save()
        } catch {
            // 创建失败时撤销刚插入的对象，避免上层文件回滚后内存上下文仍残留半成品文档。
            modelContext.delete(document)
            throw error
        }
        return document
    }

    func fetchActiveDocuments() throws -> [ScanDocument] {
        let descriptor = FetchDescriptor<ScanDocument>(
            predicate: #Predicate { document in
                document.isDeleted == false
            },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )

        return try modelContext.fetch(descriptor)
    }

    func fetchAllDocuments() throws -> [ScanDocument] {
        let descriptor = FetchDescriptor<ScanDocument>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )

        return try modelContext.fetch(descriptor)
    }

    func fetchDocument(id: UUID) throws -> ScanDocument? {
        var descriptor = FetchDescriptor<ScanDocument>(
            predicate: #Predicate { document in
                document.id == id
            }
        )
        descriptor.fetchLimit = 1

        return try modelContext.fetch(descriptor).first
    }

    func save() throws {
        try modelContext.save()
    }

    func findOrCreateTags(named names: [String]) throws -> [DocumentTag] {
        let normalizedNames = normalizedUniqueTagNames(names)
        guard !normalizedNames.isEmpty else { return [] }

        let descriptor = FetchDescriptor<DocumentTag>(sortBy: [SortDescriptor(\.name, order: .forward)])
        let existingTags = try modelContext.fetch(descriptor)
        var result: [DocumentTag] = []

        for name in normalizedNames {
            if let existingTag = existingTags.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                result.append(existingTag)
            } else {
                // 自动分类只创建用户可见的短标签，不保存 OCR 原文或命中理由，避免泄露敏感内容。
                let newTag = DocumentTag(name: name)
                modelContext.insert(newTag)
                result.append(newTag)
            }
        }

        return result.sorted { left, right in
            left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    func softDelete(_ document: ScanDocument, deletedAt: Date = Date()) throws {
        document.isDeleted = true
        document.deletedAt = deletedAt
        document.touch()
        document.markNeedsCloudSync()
        try modelContext.save()
    }

    func fetchExpiredDeletedDocuments(referenceDate: Date = Date(), retentionDays: Int = 30) throws -> [ScanDocument] {
        let descriptor = FetchDescriptor<ScanDocument>(
            predicate: #Predicate { document in
                document.isDeleted == true
            }
        )

        let cutoffDate = Calendar.current.date(
            byAdding: .day,
            value: -retentionDays,
            to: referenceDate
        ) ?? referenceDate

        // SwiftData 对可选日期比较的 Predicate 支持有限，先取回已删除记录后在内存中过滤边界日期。
        return try modelContext.fetch(descriptor).filter { document in
            guard let deletedAt = document.deletedAt else { return false }
            return deletedAt <= cutoffDate
        }
    }

    @discardableResult
    func cleanupExpiredDeletedDocuments(referenceDate: Date = Date(), retentionDays: Int = 30) throws -> Int {
        let expiredDocuments = try fetchExpiredDeletedDocuments(
            referenceDate: referenceDate,
            retentionDays: retentionDays
        )

        for document in expiredDocuments {
            modelContext.delete(document)
        }

        if !expiredDocuments.isEmpty {
            try modelContext.save()
        }

        return expiredDocuments.count
    }

    func permanentlyDelete(_ document: ScanDocument) throws {
        modelContext.delete(document)
        try modelContext.save()
    }

    /// 规范化标签名称并保留最多 5 个推荐标签，避免自动分类一次写入过多噪声标签。
    private func normalizedUniqueTagNames(_ names: [String]) -> [String] {
        var seen: Set<String> = []
        let normalizedNames = names.compactMap { rawName -> String? in
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }

            let key = name.lowercased()
            guard !seen.contains(key) else { return nil }
            seen.insert(key)
            return name
        }

        return Array(normalizedNames.prefix(5))
    }
}