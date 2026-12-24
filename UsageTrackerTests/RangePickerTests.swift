import XCTest
@testable import Omelette

/// Liquid-glass spec § Components, "Segmented controls", and § Packages P2: the
/// dashboard's range picker is the glass capsule, one short-named segment per range.
final class RangePickerTests: XCTestCase {
    func testEachRangeIsASegmentTitledWithItsShortName() {
        XCTAssertEqual(RangePicker.items(for: [.oneDay, .sevenDays, .ninetyDays]), [
            OMSegmentItem(id: "24h", title: "24h", spoken: "Last 24 hours"),
            OMSegmentItem(id: "7d", title: "7d", spoken: "Last 7 days"),
            OMSegmentItem(id: "90d", title: "90d", spoken: "Last 90 days"),
        ])
    }

    /// Spec 2026-12-23 UX pass § U6, S29: "a segmented choice speaks its full name and no "tab"".
    func testARangeIsReadInWordsAndNotAsLetters() {
        XCTAssertEqual(
            RangePicker.items(for: TimeRange.allCases).map(\.fullName),
            ["Last 5 hours", "Last 24 hours", "Last 7 days", "Last 30 days", "Last 90 days", "Last year"]
        )
    }

    func testARangeSegmentCarriesNoLogoSoItAlwaysKeepsItsWord() {
        XCTAssertTrue(RangePicker.items(for: TimeRange.allCases).allSatisfy { $0.serviceID == nil })
    }

    func testPickingASegmentPicksItsRange() {
        XCTAssertEqual(RangePicker.timeRange(forSegment: "30d", current: .sevenDays), .thirtyDays)
        XCTAssertEqual(RangePicker.timeRange(forSegment: "5h", current: .sevenDays), .fiveHours)
    }

    func testASegmentIdNoRangeAnswersToChangesNothing() {
        XCTAssertEqual(RangePicker.timeRange(forSegment: "1w", current: .thirtyDays), .thirtyDays)
    }

    func testVoiceOverCallsItTheTimeRange() {
        XCTAssertEqual(RangePicker.accessibilityName, "Time range")
    }

    func testAYearIsTheLastRangeAndTitledOneY() {
        XCTAssertEqual(TimeRange.allCases.last, .oneYear)
        XCTAssertEqual(RangePicker.items(for: [.oneYear]), [OMSegmentItem(id: "1y", title: "1y", spoken: "Last year")])
        XCTAssertEqual(RangePicker.timeRange(forSegment: "1y", current: .sevenDays), .oneYear)
    }

    func testAYearIs365Days() {
        XCTAssertEqual(TimeRange.oneYear.seconds, 365 * 24 * 3600)
    }
}
