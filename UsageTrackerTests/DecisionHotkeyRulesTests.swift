import CoreGraphics
import XCTest
@testable import Omelette

/// Features 4.5 § F7: a key answers the one request that waits. It answers nothing when there are
/// none or several, when the screen is locked, in the half second after the waiting request
/// changed, or past the request's end. An agent that needs you without a held request counts too: the
/// key opens the island, as with several requests.
final class DecisionHotkeyRulesTests: XCTestCase {
    private let received: TimeInterval = 1_700_000_000
    private var now: Date { Date(timeIntervalSince1970: received + 10) }

    private func request(_ id: String) -> PendingPermission {
        Fixture.heldRequest(id: id, sessionID: "claude:\(id)", summary: "npm test", receivedAt: received)
    }

    /// Every held request's agent needs you, and `others` do without one that is held.
    private func action(
        _ ids: [String], others: Set<String> = [], locked: Bool = false, sinceChange: TimeInterval = 5,
        decision: PermissionDecision = .allow, now: Date? = nil
    ) -> DecisionHotkeyRules.Action {
        DecisionHotkeyRules.action(
            pending: ids.map(request), waiting: others.union(ids.map { "claude:\($0)" }), isLocked: locked, sinceChange: sinceChange,
            decision: decision, now: now ?? self.now
        )
    }

    func testWithNothingWaitingAKeyDoesNothing() {
        XCTAssertEqual(action([]), .nothing(.nothingWaits))
        XCTAssertEqual(action([], decision: .deny), .nothing(.nothingWaits))
        XCTAssertEqual(action([], sinceChange: 0), .nothing(.nothingWaits), "the last one has just gone")
    }

    func testTheOneWaitingRequestIsAnswered() {
        XCTAssertEqual(action(["a"]), .answer(id: "a", decision: .allow))
        XCTAssertEqual(action(["a"], decision: .deny), .answer(id: "a", decision: .deny))
    }

    func testWithSeveralWaitingEitherKeyOpensTheIslandAndAnswersNothing() {
        XCTAssertEqual(action(["b", "a"]), .openIsland)
        XCTAssertEqual(action(["b", "a"], decision: .deny), .openIsland)
        XCTAssertEqual(action(["c", "b", "a"]), .openIsland)
    }

    // MARK: Another agent needs you

    private func session(_ id: String, _ state: AgentState, attention: AgentAttention? = nil) -> AgentSession {
        var session = Fixture.agentSession(sessionID: id, state: state)
        session.attention = attention
        return session
    }

    /// Its terminal is in front or its hold ran out: the person may be reading that prompt.
    func testWithAnotherAgentWaitingUnheldEitherKeyOpensTheIslandAndAnswersNothing() {
        XCTAssertEqual(action(["b"], others: ["claude:a"]), .openIsland)
        XCTAssertEqual(action(["b"], others: ["claude:a"], decision: .deny), .openIsland)
        XCTAssertEqual(action(["b"], others: ["codex:b"]), .openIsland, "another agent with the same id")
    }

    func testTheOtherAgentsWaitChangesNoOtherDoubtfulCase() {
        let end = Date(timeIntervalSince1970: received + 120)
        XCTAssertEqual(action(["b"], others: ["claude:a"], locked: true), .nothing(.locked))
        XCTAssertEqual(action([], others: ["claude:a"]), .nothing(.nothingWaits))
        XCTAssertEqual(action(["b"], others: ["claude:a"], sinceChange: 0.2), .nothing(.early))
        XCTAssertEqual(action(["b"], others: ["claude:a"], now: end), .openIsland, "two wait: look first")
    }

    /// The broker holds the request before the store hears of it, so its own agent may not be listed yet.
    func testTheHeldRequestsOwnAgentIsNoSecondOne() {
        for waiting in [[], ["claude:a"]] as [Set<String>] {
            XCTAssertEqual(
                DecisionHotkeyRules.action(
                    pending: [request("a")], waiting: waiting, isLocked: false, sinceChange: 5,
                    decision: .allow, now: now
                ),
                .answer(id: "a", decision: .allow)
            )
        }
    }

    /// As the list and `WaitingAnnouncer` count them: by the state, whatever the agent waits for.
    func testAnAgentWaitsWhenItsRowNeedsYou() {
        let sessions = [
            session("held", .needsYou), session("asks", .needsYou, attention: .question(count: 1, multiSelect: false)),
            session("plans", .needsYou, attention: .plan), session("works", .working), session("done", .done),
            session("idle", .idle),
        ]
        XCTAssertEqual(DecisionHotkeyRules.waiting(in: sessions), ["claude:held", "claude:asks", "claude:plans"])
        XCTAssertEqual(DecisionHotkeyRules.waiting(in: []), [])
    }

    func testALockedScreenIgnoresTheKeys() {
        XCTAssertEqual(action(["a"], locked: true), .nothing(.locked))
        XCTAssertEqual(action(["b", "a"], locked: true), .nothing(.locked))
        XCTAssertEqual(action(["a"], locked: true, sinceChange: 0), .nothing(.locked), "whatever else is wrong with it")
    }

    /// A time below zero is a press made before the change.
    func testForHalfASecondAfterAChangeTheKeysDoNothing() {
        for early in [-3, 0, 0.49] as [TimeInterval] {
            XCTAssertEqual(action(["a"], sinceChange: early), .nothing(.early), "\(early)")
            XCTAssertEqual(action(["b", "a"], sinceChange: early), .nothing(.early), "\(early)")
        }
        XCTAssertEqual(action(["a"], sinceChange: 0.5), .answer(id: "a", decision: .allow))
        XCTAssertEqual(action(["b", "a"], sinceChange: 0.5), .openIsland)
    }

    /// The broker's timer stops while the Mac sleeps, so a request can still be listed past its end.
    func testARequestPastItsEndIsNotAnswered() {
        let end = Date(timeIntervalSince1970: received + 120)
        XCTAssertEqual(action(["a"], now: end.addingTimeInterval(-1)), .answer(id: "a", decision: .allow))
        XCTAssertEqual(action(["a"], now: end), .nothing(.expired))
        XCTAssertEqual(action(["b", "a"], now: end), .openIsland, "two are listed: look first")
    }

    func testTheKeysAreAskedForOnlyWhileTheSwitchIsOnAndARequestWaits() {
        XCTAssertTrue(DecisionHotkeyRules.shouldRegister(enabled: true, pending: [request("a")]))
        XCTAssertTrue(DecisionHotkeyRules.shouldRegister(enabled: true, pending: [request("b"), request("a")]))
        XCTAssertFalse(DecisionHotkeyRules.shouldRegister(enabled: true, pending: []))
        XCTAssertFalse(DecisionHotkeyRules.shouldRegister(enabled: false, pending: [request("a")]))
    }

    // MARK: The lock

    private let onConsole = kCGSessionOnConsoleKey as String

    /// `PresenceMonitor` hears a lock as it happens; one that began before Brioche started only the
    /// login session knows.
    func testALockHeardOrReadSilencesTheKeys() {
        let unlocked: [String: Any] = [onConsole: true]
        XCTAssertFalse(DecisionHotkeyRules.isLocked(presence: false, session: unlocked))
        XCTAssertTrue(DecisionHotkeyRules.isLocked(presence: true, session: unlocked))
        let locked: [String: Any] = [onConsole: true, "CGSSessionScreenIsLocked": true]
        XCTAssertTrue(DecisionHotkeyRules.isLocked(presence: false, session: locked))
    }

    /// Fast user switching: someone else's desktop is on the screen.
    func testALoginThatIsNotOnTheScreenCountsAsLocked() {
        XCTAssertTrue(DecisionHotkeyRules.isLocked(presence: false, session: [onConsole: false]))
    }

    func testASessionThatDoesNotSayCountsAsLocked() {
        XCTAssertTrue(DecisionHotkeyRules.isLocked(presence: false, session: nil))
        XCTAssertTrue(DecisionHotkeyRules.isLocked(presence: false, session: [:]))
    }

    func testAPressIsDatedByItsEventAndOneWithoutATimeByItsArrival() {
        XCTAssertEqual(DecisionHotkeyRules.sinceChange(pressedAt: 101, changedAt: 100, uptime: 130), 1)
        XCTAssertEqual(DecisionHotkeyRules.sinceChange(pressedAt: 99, changedAt: 100, uptime: 130), -1)
        XCTAssertEqual(DecisionHotkeyRules.sinceChange(pressedAt: 0, changedAt: 100, uptime: 130), 30)
    }
}
