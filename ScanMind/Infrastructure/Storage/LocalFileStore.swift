import Foundation

/// 基于 App Sandbox 的本地文件存储。
///
/// 路径规则固定为 `{docID}/original|pdf|thumb/文件名`，根目录默认位于 Application Support/ScanMindDocuments。
/// 写入使用原子写入或先删后复制，避免半写入文件被后续流程读取。
final class LocalFileStore: FileStore {
    private let rootDirectory: URL
    private let fileManager: FileManager

    init(
        rootDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws {
        self.fileManager = fileManager
        self.rootDirectory = try rootDirectory ?? Self.defaultRootDirectory(fileManager: fileManager)
        try fileManager.createDirectory(at: self.rootDirectory, withIntermediateDirectories: true)
    }

    func directory(for documentID: UUID, kind: DocumentFileKind) throws -> URL {
        let directory = rootDirectory
            .appendingPathComponent(documentID.uuidString, isDirectory: true)
            .appendingPathComponent(kind.rawValue, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func save(_ data: Data, documentID: UUID, kind: DocumentFileKind, fileName: String) throws -> String {
        let targetURL = try directory(for: documentID, kind: kind).appendingPathComponent(fileName)
        try data.write(to: targetURL, options: .atomic)
        return relativePath(for: targetURL)
    }

    func copyFile(from sourceURL: URL, documentID: UUID, kind: DocumentFileKind, fileName: String) throws -> String {
        let targetURL = try directory(for: documentID, kind: kind).appendingPathComponent(fileName)

        // 文件导入可能重复保存同名文件，先移除旧文件可避免 FileManager.copyItem 抛出“已存在”错误。
        if fileManager.fileExists(atPath: targetURL.path) {
            try fileManager.removeItem(at: targetURL)
        }

        try fileManager.copyItem(at: sourceURL, to: targetURL)
        return relativePath(for: targetURL)
    }

    func deleteDocumentDirectory(documentID: UUID) throws {
        let directory = rootDirectory.appendingPathComponent(documentID.uuidString, isDirectory: true)
        guard fileManager.fileExists(atPath: directory.path) else { return }
        try fileManager.removeItem(at: directory)
    }

    func url(for relativePath: String) -> URL {
        rootDirectory.appendingPathComponent(relativePath)
    }

    /// 计算默认根目录。
    ///
    /// - Throws: 当系统无法返回 Application Support 目录时抛出 FileManager 底层错误。
    private static func defaultRootDirectory(fileManager: FileManager) throws -> URL {
        try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        .appendingPathComponent("ScanMindDocuments", isDirectory: true)
    }

    private func relativePath(for url: URL) -> String {
        let rootPath = rootDirectory.standardizedFileURL.path
        let targetPath = url.standardizedFileURL.path

        guard targetPath.hasPrefix(rootPath) else {
            return url.lastPathComponent
        }

        return String(targetPath.dropFirst(rootPath.count + 1))
    }
}