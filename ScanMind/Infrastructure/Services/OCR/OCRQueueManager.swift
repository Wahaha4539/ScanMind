import Foundation

/// OCR 队列管理器。
///
/// 使用 `TaskGroup` 按固定并发数处理多页 OCR，调用方可以在保存文档后复用该类型控制 CPU 与内存压力。
struct OCRQueueManager: Sendable {
    private let service: any OCRService
    private let maximumConcurrentTasks: Int

    /// 创建 OCR 队列管理器。
    ///
    /// - Parameters:
    ///   - service: 实际执行单页识别的 OCR 服务。
    ///   - maximumConcurrentTasks: 最大并发页数，小于 1 时会被钳制为 1。
    init(service: any OCRService, maximumConcurrentTasks: Int = 2) {
        self.service = service
        self.maximumConcurrentTasks = max(1, maximumConcurrentTasks)
    }

    /// 受限并发识别多页图片。
    ///
    /// - Parameters:
    ///   - pages: 待识别页面。返回结果会保持与输入页面相同的顺序。
    ///   - configuration: OCR 识别配置。
    /// - Returns: 与输入页面一一对应的 OCR 结果。
    /// - Throws: 任一页面识别失败或任务取消时抛出错误，并取消剩余页面。
    func recognizeText(
        in pages: [OCRInputPage],
        configuration: OCRConfiguration = .init()
    ) async throws -> [OCRResult] {
        guard !pages.isEmpty else { return [] }

        var nextPageIndex = 0
        var orderedResults = Array<OCRResult?>(repeating: nil, count: pages.count)
        let initialTaskCount = min(maximumConcurrentTasks, pages.count)

        return try await withThrowingTaskGroup(of: IndexedOCRResult.self) { group in
            func enqueueNextPageIfNeeded() {
                guard nextPageIndex < pages.count else { return }

                let resultIndex = nextPageIndex
                let page = pages[resultIndex]
                nextPageIndex += 1

                group.addTask {
                    try Task.checkCancellation()
                    let result = try await service.recognizeText(in: page, configuration: configuration)
                    return IndexedOCRResult(index: resultIndex, result: result)
                }
            }

            // 先填满并发窗口；每完成一页再补一页，避免一次性创建过多图片识别任务导致内存峰值过高。
            for _ in 0..<initialTaskCount {
                enqueueNextPageIfNeeded()
            }

            while let indexedResult = try await group.next() {
                orderedResults[indexedResult.index] = indexedResult.result
                enqueueNextPageIfNeeded()
            }

            return orderedResults.compactMap { $0 }
        }
    }
}

/// 带输入下标的 OCR 结果，用于并发完成后恢复原始页面顺序。
private struct IndexedOCRResult: Sendable {
    let index: Int
    let result: OCRResult
}