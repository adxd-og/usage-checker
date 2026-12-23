import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: "finished" is sent three seconds after the `Stop`, and not at
/// all when the session works again by then. The clock is the test's: `fire` runs the timers in the
/// order they were set.
@MainActor
final class FinishedBannersTests: XCTestCase {
    private var timers: [(delay: TimeInterval, run: @MainActor () -> Void)] = []
    private var sent: [Int] = []

    private func makeBanners() -> FinishedBanners {
        FinishedBanners(
            after: { [unowned self] delay, run in self.timers.append((delay, run)) },
            send: { [unowned self] in self.sent.append($0.turns) }
        )
    }

    private func fire() { timers.removeFirst().run() }

    /// `turns` tells one banner from the next.
    private func session(_ state: AgentState = .done, source: AgentSource = .claude, turns: Int = 1) -> AgentSession {
        Fixture.agentSession(source: source, state: state, turns: turns)
    }

    func testTheBannerComesThreeSecondsAfterTheStop() {
        let banners = makeBanners()
        banners.finished(session())
        banners.follow([session()])
        XCTAssertEqual(timers.map(\.delay), [3])
        XCTAssertEqual(sent, [])
        fire()
        XCTAssertEqual(sent, [1])
    }

    func testASessionThatWorksAgainOrAsksGetsNone() {
        for state in [AgentState.working, .needsYou] {
            let banners = makeBanners()
            banners.finished(session())
            banners.follow([session(state)])
            banners.follow([session()])
            fire()
            XCTAssertEqual(sent, [], "\(state)")
        }
    }

    func testANewerStopWaitsItsOwnThreeSeconds() {
        let banners = makeBanners()
        banners.finished(session(turns: 1))
        banners.finished(session(turns: 2))
        fire()
        XCTAssertEqual(sent, [], "the first one's time is up, and it is not the last turn any more")
        fire()
        XCTAssertEqual(sent, [2])
    }

    /// `claude -p` ends its session right after the turn.
    func testASessionThatEndedStillGetsItsBanner() {
        let banners = makeBanners()
        banners.finished(session())
        banners.follow([])
        fire()
        XCTAssertEqual(sent, [1])
    }

    func testCodexsBannerGoesAtOnce() {
        let banners = makeBanners()
        banners.finished(session(source: .codex))
        XCTAssertTrue(timers.isEmpty)
        XCTAssertEqual(sent, [1])
        XCTAssertEqual(TurnEndRules.finishedDelay(for: .claude), 3)
        XCTAssertEqual(TurnEndRules.finishedDelay(for: .codex), 0)
    }
}
