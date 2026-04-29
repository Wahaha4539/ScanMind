import Foundation

/// OCR 文字识别服务接口。
///
/// 实现方只负责识别图片并返回结构化文本；不直接保存结果，便于调用方统一处理事务、重试和状态更新。
protocol OCRService: Sendable {
    /// 识别单页图片。
    ///
    /// - Parameters:
    ///   - page: 待识别页面。
    ///   - configuration: OCR 识别配置。
    /// - Returns: 单页 OCR 结构化结果。
    /// - Throws: 图片不存在、解码失败或系统 OCR 失败时抛出错误。
    func recognizeText(in page: OCRInputPage, configuration: OCRConfiguration) async throws -> OCRResult

    /// 批量识别多页图片。
    ///
    /// 默认实现交给 `OCRQueueManager` 做受限并发，避免大文档一次性启动过多 Vision 任务。
    func recognizeText(in pages: [OCRInputPage], configuration: OCRConfiguration) async throws -> [OCRResult]
}

extension OCRService {
    func recognizeText(in pages: [OCRInputPage], configuration: OCRConfiguration = .init()) async throws -> [OCRResult] {
        let queueManager = OCRQueueManager(service: self)
        return try await queueManager.recognizeText(in: pages, configuration: configuration)
    }
}