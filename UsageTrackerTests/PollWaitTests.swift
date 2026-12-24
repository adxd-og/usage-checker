import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P8: a setting written from outside counts at the next read, and
/// the refresh interval is one. Whatever number is stored, the poll loop waits for a time it can wait.
final class PollWaitTests: XCTestCase {
    func testAnIntervalSettingsOffersIsWaitedAsItIs() {
        for interval in RefreshInterval.allCases {
            XCTAssertEqual(AppState.pollWait(storedSeconds: interval.rawValue), interval.rawValue, interval.label)
        }
    }

    /// Settings writes none of these; `defaults write` takes any number.
    func testAnyOtherNumberWaitsFifteenSecondsAtLeastAndADayAtMost() {
        let short = [Int.min, -1, 0, 14, 15, 16]
        XCTAssertEqual(short.map(AppState.pollWait(storedSeconds:)), [15, 15, 15, 15, 15, 16])
        let long = [86_399, 86_400, 86_401, 99_999_999_999, Int.max]
        XCTAssertEqual(long.map(AppState.pollWait(storedSeconds:)), [86_399, 86_400, 86_400, 86_400, 86_400])
    }
}
