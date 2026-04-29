import XCTest
@testable import ScanMind

/// 订阅免费额度规则测试。
///
/// 覆盖每月 20 次扫描/OCR 计数和跨月重置，避免后续调整付费墙触发逻辑时误锁定免费用户。
final class SubscriptionUsageStoreTests: XCTestCase {
    func testUsageCountsScanAndOCRWithinCurrentMonth() throws {
        let suiteName = "SubscriptionUsageStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SubscriptionUsageStore(userDefaults: defaults, now: { Self.makeDate(year: 2026, month: 4, day: 29) })

        let snapshot = store.consume([.scan, .ocr, .ocr])

        XCTAssertEqual(snapshot.scanCount, 1)
        XCTAssertEqual(snapshot.ocrCount, 2)
        XCTAssertEqual(snapshot.remainingCount(for: .scan), 19)
        XCTAssertEqual(snapshot.remainingCount(for: .ocr), 18)
    }

    func testUsageResetsWhenMonthChanges() throws {
        let suiteName = "SubscriptionUsageStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var currentDate = Self.makeDate(year: 2026, month: 4, day: 30)
        let store = SubscriptionUsageStore(userDefaults: defaults, now: { currentDate })
        _ = store.consume([.scan, .ocr])

        currentDate = Self.makeDate(year: 2026, month: 5, day: 1)
        let nextMonthSnapshot = store.snapshot()

        XCTAssertEqual(nextMonthSnapshot.periodIdentifier, "2026-05")
        XCTAssertEqual(nextMonthSnapshot.scanCount, 0)
        XCTAssertEqual(nextMonthSnapshot.ocrCount, 0)
        XCTAssertTrue(nextMonthSnapshot.isAvailable(for: .scan))
        XCTAssertTrue(nextMonthSnapshot.isAvailable(for: .ocr))
    }

    func testQuotaAvailabilityBecomesFalseAtFreeLimit() {
        let snapshot = SubscriptionQuotaSnapshot(periodIdentifier: "2026-04", scanCount: 20, ocrCount: 20)

        XCTAssertFalse(snapshot.isAvailable(for: .scan))
        XCTAssertFalse(snapshot.isAvailable(for: .ocr))
        XCTAssertEqual(snapshot.remainingCount(for: .scan), 0)
        XCTAssertEqual(snapshot.remainingCount(for: .ocr), 0)
    }

    /// 创建无时区歧义的测试日期。
    private static func makeDate(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.year = year
        components.month = month
        components.day = day
        return components.date ?? Date(timeIntervalSince1970: 0)
    }
}