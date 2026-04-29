import Foundation

/// 文档扫描服务接口。
///
/// 扫描通常需要展示系统 UI，因此协议标记为 `@MainActor`。实现方只负责捕获页面和写入临时图片，
/// 不直接写数据库，便于调用方决定 SwiftData/Core Data 的事务边界。
@MainActor
protocol ScanCaptureService {
    /// 当前设备和系统版本是否支持扫描能力。
    func isAvailable() -> Bool

    /// 启动扫描并返回扫描结果。
    ///
    /// - Parameter configuration: 扫描输出配置。
    /// - Returns: 包含页面图片地址和元数据的扫描结果。
    /// - Throws: 用户取消、平台不支持、图片编码失败等错误。
    func startScan(configuration: ScanCaptureConfiguration) async throws -> ScanCaptureResult
}