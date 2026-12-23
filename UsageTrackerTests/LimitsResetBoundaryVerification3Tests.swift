import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2: a window the status line fed is current up to the reset its reading
/// names, and not a moment less.
final class LimitsResetBoundaryVerification3Tests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_034_700)

    /// The other edge of the rule: at the reset the number is last known, a second before it the
    /// window still warns.
    func testAFedWindowStillAlarmsASecondBeforeItsReset() {
        let claude = Fixture.claudeFedByTheStatusLine(minutesAgo: 10, now: now, sessionResetsIn: 1.0 / 60)
        XCTAssertEqual(claude.buckets[0].resetsAt, now.addingTimeInterval(1), "the fixture's reset is a second ahead")
        XCTAssertFalse(claude.isLastKnown(claude.buckets[0], now: now))
        XCTAssertEqual(
            PetAlertSelector.alert(in: [claude], finalWarning: 95, enabledIDs: ["claude"], now: now)?.bucket.id,
            "five_hour"
        )
    }

    /// The status line feeds the weekly window too: past its reset its number is the week before's.
    func testAFedWeekPastItsResetIsLastKnownToo() {
        let week = Fixture.bucket(
            id: "seven_day", label: "All models", percent: 99, resetsAt: now.addingTimeInterval(-60),
            kind: .weekly, source: .statusLine, asOf: now.addingTimeInterval(-600)
        )
        let claude = Fixture.snapshot(id: "claude", buckets: [week], state: .error, at: now.addingTimeInterval(-3 * 3_600))
        XCTAssertTrue(claude.isLastKnown(week, now: now))
        XCTAssertNil(PetAlertSelector.alert(in: [claude], finalWarning: 95, enabledIDs: ["claude"], now: now))
    }
}
