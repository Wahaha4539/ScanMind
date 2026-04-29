import Foundation

/// ScanMind 统一应用错误类型。
///
/// 用于在 UI、用例和基础设施之间传递可展示的错误信息。当前先覆盖通用错误场景，
/// 具体业务错误可以通过 `underlying` 保留底层错误，或在后续 Epic 中继续扩展 case。
enum AppError: LocalizedError, Equatable {
    case permissionDenied(reason: String)
    case fileOperationFailed(reason: String)
    case persistenceFailed(reason: String)
    case serviceUnavailable(reason: String)
    case unknown(reason: String)

    var errorDescription: String? {
        switch self {
        case let .permissionDenied(reason):
            return "权限不足：\(reason)"
        case let .fileOperationFailed(reason):
            return "文件操作失败：\(reason)"
        case let .persistenceFailed(reason):
            return "数据保存失败：\(reason)"
        case let .serviceUnavailable(reason):
            return "服务不可用：\(reason)"
        case let .unknown(reason):
            return "未知错误：\(reason)"
        }
    }
}