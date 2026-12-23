import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P9, the moments a line of a local log can name: from
/// 2000-01-01 to a day after now, both ends included.
final class LogTimeRulesTests: XCTestCase {
    /// 2026-11-06 18:00 UTC, a Friday.
    private let now = Date(timeIntervalSince1970: 1_793_988_000)

    func testTheFirstMomentOf2000AndADayAheadAreRealTime() {
        for moment in [ServerReadingRules.earliestDate, now, now.addingTimeInterval(86_400)] {
            XCTAssertTrue(LogTimeRules.isRealTime(moment, now: now), "\(moment)")
        }
    }

    func testASecondPastEitherEndIsNot() {
        for moment in [ServerReadingRules.earliestDate.addingTimeInterval(-1), now.addingTimeInterval(86_401)] {
            XCTAssertFalse(LogTimeRules.isRealTime(moment, now: now), "\(moment)")
        }
    }

    func testAMomentNoCalendarHoldsIsNot() {
        for seconds in [1e300, -1e300, .infinity, -.infinity, .nan] {
            XCTAssertFalse(LogTimeRules.isRealTime(Date(timeIntervalSince1970: seconds), now: now), "\(seconds)")
        }
    }
}
