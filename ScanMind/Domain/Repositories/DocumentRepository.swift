import Foundation

/// 文档仓储协议。
///
/// 定义文档元数据的最小 CRUD 边界，不暴露 SwiftData 的 `ModelContext`，方便后续替换为内存仓储、
/// CloudKit 同步仓储或测试替身。所有方法都有持久化副作用或读取本地数据库。
@MainActor
protocol DocumentRepository {
    /// 新增一份文档并持久化。
    @discardableResult
    func create(_ document: ScanDocument) throws -> ScanDocument

    /// 查询未软删除的文档列表。
    func fetchActiveDocuments() throws -> [ScanDocument]

    /// 查询全部文档，包括回收站中的软删除记录。
    ///
    /// 云同步需要把删除状态同步到其他设备，因此不能只读取文档库中可见的活跃文档。
    func fetchAllDocuments() throws -> [ScanDocument]

    /// 按 ID 查询单份文档。
    func fetchDocument(id: UUID) throws -> ScanDocument?

    /// 保存当前上下文中的文档修改。
    func save() throws

    /// 查找或创建指定名称的标签。
    ///
    /// - Parameter names: 已规范化或待规范化的标签名称，调用方可传入自动分类推荐标签。
    /// - Returns: 与名称对应的标签模型，顺序按名称排序。
    /// - Throws: 标签查询或插入失败时抛出底层持久化错误。
    func findOrCreateTags(named names: [String]) throws -> [DocumentTag]

    /// 软删除文档，默认进入回收站而不是立即移除文件和数据库记录。
    func softDelete(_ document: ScanDocument, deletedAt: Date) throws

    /// 查询超过保留期限的软删除文档。
    func fetchExpiredDeletedDocuments(referenceDate: Date, retentionDays: Int) throws -> [ScanDocument]

    /// 清理超过保留期限的软删除文档，返回清理数量。
    @discardableResult
    func cleanupExpiredDeletedDocuments(referenceDate: Date, retentionDays: Int) throws -> Int

    /// 永久删除文档记录。
    func permanentlyDelete(_ document: ScanDocument) throws
}