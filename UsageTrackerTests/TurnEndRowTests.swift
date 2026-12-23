import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: the row's words, its dimming and what VoiceOver hears come
/// from the state and the reason together.
final class TurnEndRowTests: XCTestCase {
    private let locale = Locale(identifier: "en_GB")
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = locale
        return c
    }
    /// Sunday 2026-09-06 11:20 UTC.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 11, minute: 20))!
    }

    private func row(
        _ end: AgentTurnEnd?, state: AgentState = .idle, activity: String? = "Edit a.swift"
    ) -> AgentSession {
        var session = Fixture.agentSession(state: state, activity: activity, stateSince: now.addingTimeInterval(-300))
        session.activityDetail = "/Users/me/Desktop/Usage tracker/a.swift"
        session.turnEnd = end
        return session
    }

    func testTheReasonStandsWhereTheActivityDid() {
        let cases: [(AgentTurnEnd, AgentState, String)] = [
            (AgentTurnEnd(reason: .error, error: "server_error"), .idle, "Stopped: server error"),
            (AgentTurnEnd(reason: .interrupted), .idle, "Interrupted"),
            (AgentTurnEnd(reason: .limit), .idle, "Rate limited"),
            (AgentTurnEnd(reason: .background, agents: 2), .working, "Waiting for 2 background agents"),
        ]
        for (end, state, words) in cases {
            for providerTab in [false, true] {
                XCTAssertEqual(AgentRowText.rowSubtitle(for: row(end, state: state), providerTab: providerTab), words)
            }
            XCTAssertEqual(AgentRowText.rowSubtitle(for: row(end, state: state, activity: nil), providerTab: false), words)
        }
        XCTAssertEqual(AgentRowText.rowSubtitle(for: row(nil), providerTab: false), "Edit a.swift")
    }

    func testALimitSaysWhenItIsBackByTheReadersClock() {
        let limited = row(AgentTurnEnd(reason: .limit, resetsAt: now.addingTimeInterval(160 * 60)))
        XCTAssertEqual(
            AgentRowText.reasonPhrase(for: limited, now: now, calendar: calendar, locale: locale),
            "Usage limit · back 14:00"
        )
        XCTAssertNil(AgentRowText.reasonPhrase(for: row(nil), now: now, calendar: calendar, locale: locale))
    }

    /// Nothing but the clock moves a row that waits for its limit: at the reset its words change.
    func testTheLineTurnsWhenTheLimitIsBack() {
        let reset = now.addingTimeInterval(160 * 60)
        let limited = row(AgentTurnEnd(reason: .limit, resetsAt: reset))
        XCTAssertEqual(
            AgentRowText.reasonPhrase(for: limited, now: reset, calendar: calendar, locale: locale),
            "Usage limit · back since 14:00"
        )
        for moment in [now, reset, reset.addingTimeInterval(3_600)] {
            let words = AgentRowText.reasonPhrase(for: limited, now: moment)
            XCTAssertEqual(AgentRowText.rowSubtitle(for: limited, providerTab: false, now: moment), words)
            XCTAssertEqual(AgentRowText.badgedSubtitle(for: limited, now: moment), words)
        }
        XCTAssertTrue(AgentRowText.reasonMovesWithTheClock(limited))
        for end in [nil, AgentTurnEnd(reason: .limit), AgentTurnEnd(reason: .interrupted)] {
            XCTAssertFalse(AgentRowText.reasonMovesWithTheClock(row(end)))
        }
    }

    func testALimitThatIsBackFollowsTheNeedsYouBadge() {
        let back = row(AgentTurnEnd(reason: .limitBack), state: .needsYou)
        XCTAssertEqual(AgentRowText.badgedSubtitle(for: back), "Limit is back · press Enter")
        XCTAssertEqual(AgentRowText.rowSubtitle(for: back, providerTab: true), "Limit is back · press Enter")
    }

    func testAHeldRequestGoesBeforeTheReason() {
        let look = AgentHeldLook(summary: "Bash: rm -rf build", spokenSummary: "Bash: rm -rf build", excerpt: nil, fullText: nil)
        let waiting = row(AgentTurnEnd(reason: .background, agents: 1), state: .needsYou)
        XCTAssertEqual(AgentRowText.badgedSubtitle(for: waiting, look: look), "Bash: rm -rf build")
        XCTAssertEqual(AgentRowText.rowSubtitle(for: waiting, providerTab: false, look: look), "Bash: rm -rf build")
    }

    func testTheRowOpensNoTextOfTheCallBefore() {
        XCTAssertNil(AgentRowText.fullText(for: row(AgentTurnEnd(reason: .interrupted)), look: nil))
        XCTAssertNotNil(AgentRowText.fullText(for: row(nil), look: nil))
    }

    func testVoiceOverHearsTheReasonInPlaceOfTheActivity() {
        XCTAssertEqual(
            AgentRowText.accessibilityLabel(
                for: row(AgentTurnEnd(reason: .error, error: "server_error")), now: now,
                calendar: calendar, locale: locale
            ),
            "Usage tracker, Claude Code, Idle, Stopped: server error, 5 minutes ago"
        )
        XCTAssertEqual(
            AgentRowText.accessibilityLabel(
                for: row(AgentTurnEnd(reason: .limit, resetsAt: now.addingTimeInterval(160 * 60))), now: now,
                calendar: calendar, locale: locale
            ),
            "Usage tracker, Claude Code, Idle, Usage limit, back 14:00, 5 minutes ago"
        )
    }

    func testOnlyAnErrorIsNotDimmed() {
        XCTAssertEqual(AgentsSection.rowOpacity(for: row(AgentTurnEnd(reason: .error, error: "server_error"))), 1)
        for end in [nil, AgentTurnEnd(reason: .limit), AgentTurnEnd(reason: .interrupted)] {
            XCTAssertEqual(AgentsSection.rowOpacity(for: row(end)), 0.7)
        }
        XCTAssertEqual(AgentsSection.rowOpacity(for: row(AgentTurnEnd(reason: .background, agents: 1), state: .working)), 1)
    }

    /// A row that is held in place under the pointer after its session ended says "Done".
    func testARowThatLeftHasNoReason() {
        XCTAssertNil(AgentRowHold.departed(row(AgentTurnEnd(reason: .limitBack), state: .needsYou)).turnEnd)
    }
}
