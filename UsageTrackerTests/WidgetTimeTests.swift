import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U4: relative times move with the timeline entry's date, not
/// `Date()` at render (finding S15: WidgetKit renders the entries ahead of time, so every one
/// of them said the same). The words are the ones 4.4.0 prints.
final class WidgetTimeTests: XCTestCase {
    /// 2026-12-23 14:05:00 UTC.
    private let at = Date(timeIntervalSince1970: 1_798_034_700)

    func testAnAgeIsMeasuredFromTheDateItIsGiven() {
        let cases: [(TimeInterval, String)] = [
            (0, "just now"), (4, "just now"), (5, "5 sec ago"), (59, "59 sec ago"),
            (60, "1 min ago"), (3_599, "59 min ago"), (3_600, "1h ago"),
            (86_399, "23h ago"), (86_400, "1d ago"),
        ]
        for (age, words) in cases {
            XCTAssertEqual(WidgetTime.ago(at, now: at.addingTimeInterval(age)), words, "\(age) s")
        }
    }

    func testAStampLaterThanTheClockReadsJustNow() {
        XCTAssertEqual(WidgetTime.ago(at, now: at.addingTimeInterval(-3_600)), "just now")
    }

    func testEachEntryPrintsTheAgeItsOwnDateGives() {
        let lines = [0, 5, 10, 55].map { minutes in
            WidgetCopy.updated(WidgetMoment(updatedAt: at, now: at.addingTimeInterval(minutes * 60)))
        }
        XCTAssertEqual(lines, ["Updated just now", "Updated 5 min ago", "Updated 10 min ago", "Updated 55 min ago"])
    }

    func testACountdownIsMeasuredFromTheDateItIsGiven() {
        let cases: [(TimeInterval, String)] = [
            (60, "in 1m"), (3_599, "in 59m"), (3_600, "in 1h"), (8_220, "in 2h"), (86_400, "in 1d"),
        ]
        for (left, words) in cases {
            XCTAssertEqual(WidgetTime.until(at.addingTimeInterval(left), now: at), words, "\(left) s")
        }
    }

    func testAPastResetReadsNow() {
        XCTAssertEqual(WidgetTime.until(at, now: at), "now")
        XCTAssertEqual(WidgetTime.until(at.addingTimeInterval(-3_600), now: at), "now")
    }

    func testOneResetCountsDownAcrossTheEntries() {
        let reset = at.addingTimeInterval(62 * 60)
        XCTAssertEqual(
            [0, 3, 62].map { WidgetTime.until(reset, now: at.addingTimeInterval($0 * 60)) },
            ["in 1h", "in 59m", "now"]
        )
    }
}
