import Foundation

/// 文档文件类型。
///
/// 用于把原图、PDF、缩略图隔离到稳定目录，便于删除、回滚和未来云同步。
enum DocumentFileKind: String, Sendable {
    case original
    case pdf
    case thumb
}

/// 文件存储协议。
///
/// 只负责文件系统读写与路径规则，不写数据库。调用方需要自行把返回的相对路径写入文档模型。
protocol FileStore {
    /// 返回指定文档和文件类型的目录地址，必要时创建目录。
    func directory(for documentID: UUID, kind: DocumentFileKind) throws -> URL

    /// 保存二进制数据到指定文档目录，并返回相对于根目录的路径。
    func save(_ data: Data, documentID: UUID, kind: DocumentFileKind, fileName: String) throws -> String

    /// 将已有文件复制进文档目录，并返回相对于根目录的路径。
    func copyFile(from sourceURL: URL, documentID: UUID, kind: DocumentFileKind, fileName: String) throws -> String

    /// 删除整份文档的文件目录。
    func deleteDocumentDirectory(documentID: UUID) throws

    /// 将相对路径解析为绝对 URL。
    func url(for relativePath: String) -> URL
}