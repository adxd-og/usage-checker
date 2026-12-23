import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: the banners of a turn that did not end in the usual way.
final class TurnEndBannerTests: XCTestCase {
    private func row(_ end: AgentTurnEnd?, state: AgentState) -> AgentSession {
        var session = Fixture.agentSession(state: state, activity: "Bash: swift build")
        session.turnEnd = end
        return session
    }

    func testTheNeedsYouBannerSaysTheLimitIsBack() {
        let banner = UsageNotifier.needsYouBanner(for: row(AgentTurnEnd(reason: .limitBack), state: .needsYou))
        XCTAssertEqual(banner.title, "Usage tracker needs you")
        XCTAssertNil(banner.subtitle)
        XCTAssertEqual(banner.body, "Limit is back · press Enter")
        XCTAssertEqual(
            UsageNotifier.needsYouBanner(for: row(nil, state: .needsYou)).body, "Bash: swift build"
        )
    }

    func testAnErrorsBannerSaysWhatStopped() {
        let stopped = row(AgentTurnEnd(reason: .error, error: "server_error"), state: .idle)
        XCTAssertEqual(AgentNotificationRules.attentionTitle(for: stopped), "Usage tracker · Claude Code")
        XCTAssertEqual(AgentNotificationRules.stoppedBody(for: stopped), "Stopped: server error")
    }

    func testNoOtherEndHasThatBanner() {
        XCTAssertNil(AgentNotificationRules.stoppedBody(for: row(nil, state: .done)))
        for reason in [TurnEndReason.limit, .limitBack, .interrupted, .background] {
            XCTAssertNil(AgentNotificationRules.stoppedBody(for: row(AgentTurnEnd(reason: reason), state: .idle)), "\(reason)")
        }
    }

    /// A click opens the session, as on every banner of an agent; its place is its own.
    func testAClickOnItFindsItsSession() {
        let session = row(AgentTurnEnd(reason: .error), state: .idle)
        let identifier = AgentNotificationRules.stoppedIdentifier(for: session)
        XCTAssertEqual(AgentNotificationRules.sessionID(fromIdentifier: identifier), "claude:s1")
        XCTAssertNotEqual(identifier, AgentNotificationRules.identifier(for: session))
        XCTAssertNotEqual(identifier, AgentNotificationRules.doneIdentifier(for: session))
    }

    /// As the needs-you banner goes with its answer. `claude -p` ends its session right after the
    /// failed turn, and that banner stays.
    func testItsBannerGoesWhenTheSessionGoesOnAndStaysWhenTheSessionIsGone() {
        func resumed(_ sessions: [AgentSession]) -> Set<String> {
            AgentNotificationRules.resumedSessionIDs(stopped: ["claude:s1"], sessions: sessions)
        }
        XCTAssertEqual(resumed([row(AgentTurnEnd(reason: .error, error: "server_error"), state: .idle)]), [])
        XCTAssertEqual(resumed([row(nil, state: .working)]), ["claude:s1"])
        XCTAssertEqual(resumed([row(AgentTurnEnd(reason: .limit), state: .idle)]), ["claude:s1"])
        XCTAssertEqual(resumed([]), [])
        XCTAssertEqual(AgentNotificationRules.resumedSessionIDs(stopped: [], sessions: [row(nil, state: .working)]), [])
    }
}
