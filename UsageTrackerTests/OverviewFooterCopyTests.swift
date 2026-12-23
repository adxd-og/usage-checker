import XCTest
@testable import Omelette

/// Liquid-glass spec § Screens, "Overview" (`Dashboard-Overview.dc.html`): the legend's
/// title, and its last line — the burn verdict in its colour when there is one, else the
/// mockup's "Burn rate: idle".
final class OverviewFooterCopyTests: XCTestCase {
    func testTheLegendIsTitledUsageWindows() {
        XCTAssertEqual(OverviewCopy.legendTitle, "Usage windows")
    }

    func testTheBurnLineIsTheMockupsWording() {
        XCTAssertEqual(OverviewCopy.burnLine(burn: Fixture.prediction(secondsToLimit: nil, percentPerMinute: 0),
                                             retained: false), "Burn rate: idle")
        XCTAssertEqual(OverviewCopy.burnLine(burn: Fixture.prediction(secondsToLimit: nil, percentPerMinute: 1),
                                             retained: false), "Burn rate: stable")
        XCTAssertEqual(OverviewCopy.burnLine(burn: nil, retained: false), "Burn rate: not enough data")
        XCTAssertEqual(OverviewCopy.burnLine(burn: Fixture.prediction(secondsToLimit: 2 * 3600 + 15 * 60),
                                             retained: false), "Burn rate: hit limit in 2h 15m")
    }

    func testLastKnownNumbersArePaused() {
        XCTAssertEqual(OverviewCopy.burnLine(burn: Fixture.prediction(secondsToLimit: 3600), retained: true),
                       "Burn rate: paused")
    }

    /// Spec 2026-12-23 UX pass § U2, S8: the window the pace is about decides, not its provider.
    func testTheLastLineJudgesAWindowClaudeCodeFeedsWhileClaudesOwnFetchFails() {
        let now = Date(timeIntervalSince1970: 1_798_034_700)
        func footer(fed minutes: Double, paceRead paceMinutes: Double = 2) -> OverviewLine {
            OverviewCopy.footer(
                for: Fixture.claudeFedByTheStatusLine(minutesAgo: minutes, now: now, session: 90),
                burn: Fixture.prediction(secondsToLimit: 1_800, readAt: now.addingTimeInterval(-paceMinutes * 60)),
                now: now
            )
        }
        XCTAssertEqual(footer(fed: 1), OverviewLine(text: "At this pace, limit in ~30m", token: .warning))
        XCTAssertEqual(footer(fed: 61), OverviewLine(text: "Burn rate: paused", token: .secondary))
        XCTAssertEqual(footer(fed: 1, paceRead: 11), OverviewLine(text: "Burn rate: not enough data", token: .secondary),
                       "Claude's own readings stopped, and the pace with them")
    }

    func testAVerdictThatHitsTheLimitIsAmber() {
        let verdict = BurnVerdict(willHit: true, text: "At this pace, limit in ~1h 40m")
        XCTAssertEqual(OverviewCopy.footer(verdict: verdict, burn: nil, retained: false),
                       OverviewLine(text: "At this pace, limit in ~1h 40m", token: .warning))
    }

    func testAVerdictThatDoesNotIsQuiet() {
        let verdict = BurnVerdict(willHit: false, text: "At this pace you won't hit the limit before reset")
        XCTAssertEqual(OverviewCopy.footer(verdict: verdict, burn: nil, retained: false).token, .secondary)
    }

    func testWithNoVerdictTheFooterIsTheBurnLine() {
        XCTAssertEqual(
            OverviewCopy.footer(verdict: nil, burn: Fixture.prediction(secondsToLimit: nil, percentPerMinute: 0),
                                retained: false),
            OverviewLine(text: "Burn rate: idle", token: .secondary)
        )
    }
}
