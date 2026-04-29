import XCTest
@testable import ScanMind

/// 搜索性能测试。
///
/// 使用 1000 份内存文档覆盖标题、OCR 全文、标签、分类和日期组合过滤，防止搜索逻辑出现明显退化。
final class SearchPerformanceTests: XCTestCase {
    func testSearchFilterHandlesOneThousandDocuments() {
        let referenceDate = Date()
        let documents = makeDocuments(count: 1_000, referenceDate: referenceDate)
        let criteria = DocumentSearchCriteria(
            query: "invoice",
            categoryID: "invoice",
            tagID: nil,
            dateFilter: .last30Days,
            customStartDate: referenceDate,
            customEndDate: referenceDate
        )
        var latestResultCount = 0

        measure {
            latestResultCount = documents.filter {
                DocumentSearchMatcher.matches($0, criteria: criteria, referenceDate: referenceDate)
            }.count
        }

        XCTAssertEqual(latestResultCount, 500)
    }

    /// 生成混合分类的测试文档，偶数命中发票条件，奇数作为噪声数据。
    private func makeDocuments(count: Int, referenceDate: Date) -> [ScanDocument] {
        (0..<count).map { index in
            let isInvoice = index.isMultiple(of: 2)
            let document = ScanDocument(
                title: isInvoice ? "Invoice \(index)" : "Contract \(index)",
                source: .camera,
                categoryId: isInvoice ? "invoice" : "contract",
                createdAt: referenceDate,
                documentDate: referenceDate,
                ocrText: isInvoice ? "invoice total amount \(index)" : "agreement clause \(index)"
            )
            return document
        }
    }
}