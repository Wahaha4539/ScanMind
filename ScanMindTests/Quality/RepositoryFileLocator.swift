import Foundation

/// 测试中读取仓库文件的轻量工具。
///
/// XCTest 运行时的当前目录可能位于 DerivedData，因此这里从 `#filePath` 所在源码路径向上查找仓库根目录，
/// 供 StoreKit 配置、质量清单等文档型测试稳定读取源文件。
enum RepositoryFileLocator {
    /// 定位仓库内的相对路径。
    ///
    /// - Parameters:
    ///   - relativePath: 从仓库根目录开始的相对路径，例如 `docs/TASKS.md`。
    ///   - sourceFilePath: 调用方源码文件路径，默认由编译器注入。
    /// - Returns: 找到的本地文件 URL。
    /// - Throws: 如果向上查找到文件系统根目录仍未找到目标文件，则抛出 `RepositoryFileLocatorError.fileNotFound`。
    static func url(relativePath: String, sourceFilePath: String = #filePath) throws -> URL {
        var directory = URL(fileURLWithPath: sourceFilePath).deletingLastPathComponent()

        while true {
            let candidate = directory.appendingPathComponent(relativePath)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }

            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path {
                throw RepositoryFileLocatorError.fileNotFound(relativePath)
            }
            directory = parent
        }
    }

    /// 读取仓库内 UTF-8 文本。
    static func readUTF8(relativePath: String, sourceFilePath: String = #filePath) throws -> String {
        let fileURL = try url(relativePath: relativePath, sourceFilePath: sourceFilePath)
        return try String(contentsOf: fileURL, encoding: .utf8)
    }
}

/// 仓库文件定位错误。
enum RepositoryFileLocatorError: LocalizedError, Equatable {
    case fileNotFound(String)

    var errorDescription: String? {
        switch self {
        case let .fileNotFound(relativePath):
            return "未找到仓库文件：\(relativePath)"
        }
    }
}