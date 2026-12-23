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
}
