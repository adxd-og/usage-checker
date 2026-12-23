import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O2: a click never lands on a request the user has not read. Allow and
/// Deny do not answer for half a second after their request appeared or after they last moved.
final class AgentArmingTests: XCTestCase {
    private func row(_ id: String, _ request: String? = nil, height: CGFloat = 50) -> AgentArming.Row {
        AgentArming.Row(id: id, requestID: request, height: height)
    }

    // MARK: The rule

    func testHalfASecondAfterTheLastMomentTheButtonsAnswer() {
        XCTAssertEqual(AgentArmingRules.delay, 0.5)
        XCTAssertFalse(AgentArmingRules.isArmed(since: [100], now: 100))
        XCTAssertFalse(AgentArmingRules.isArmed(since: [100], now: 100.4375))
        XCTAssertTrue(AgentArmingRules.isArmed(since: [100], now: 100.5))
        XCTAssertFalse(AgentArmingRules.isArmed(since: [90, 100.25], now: 100.5), "every moment counts")
        XCTAssertTrue(AgentArmingRules.isArmed(since: [90, 100.25], now: 100.75))
        XCTAssertLessThan(AgentArmingRules.opacity(isArmed: false), AgentArmingRules.opacity(isArmed: true))
        XCTAssertEqual(AgentArmingRules.spokenState(isArmed: false), "Not ready yet")
        XCTAssertEqual(AgentArmingRules.spokenState(isArmed: true), "")
    }

    // MARK: On a list

    func testARequestIsArmedHalfASecondAfterItAppears() {
        var arming = AgentArming()
        arming.update([row("a", "r1")], now: 100)
        XCTAssertFalse(arming.isArmed("r1", now: 100.25))
        XCTAssertTrue(arming.isArmed("r1", now: 100.5))
    }

    func testAnythingThatMovesTheButtonsDisarmsThem() {
        let moves: [(String, [AgentArming.Row])] = [
            ("the row above grew", [row("a", height: 111), row("b", "r1")]),
            ("the row above shrank", [row("a", height: 40), row("b", "r1")]),
            ("the text over them grew", [row("a"), row("b", "r1", height: 61)]),
            ("a row came in above", [row("c"), row("a"), row("b", "r1")]),
            ("two rows changed places", [row("b", "r1"), row("a")]),
        ]
        for (name, after) in moves {
            var arming = AgentArming()
            arming.update([row("a"), row("b", "r1")], now: 100)
            arming.update(after, now: 110)
            XCTAssertFalse(arming.isArmed("r1", now: 110.25), name)
            XCTAssertTrue(arming.isArmed("r1", now: 110.5), name)
        }
    }

    func testWhatHappensUnderTheButtonsLeavesThemArmed() {
        var arming = AgentArming()
        arming.update([row("a", "r1"), row("b")], now: 100)
        arming.update([row("a", "r1"), row("b", "r2", height: 120), row("c")], now: 110)
        XCTAssertTrue(arming.isArmed("r1", now: 110))
        XCTAssertFalse(arming.isArmed("r2", now: 110.25))
    }

    /// The second press of a double click finds the session's next request under the pointer.
    func testTheNextRequestOnTheSameRowWaitsItsOwnHalfSecond() {
        var arming = AgentArming()
        arming.update([row("a", "r1")], now: 100)
        arming.update([row("a", "r2")], now: 110)
        XCTAssertFalse(arming.isArmed("r2", now: 110.25))
        XCTAssertTrue(arming.isArmed("r2", now: 110.5))
        XCTAssertFalse(arming.isArmed("r1", now: 120), "answered: there is nothing to press")
    }

    func testARequestTheListHasNotDrawnIsNotArmed() {
        let arming = AgentArming()
        XCTAssertFalse(arming.isArmed("r1", now: 100))
        XCTAssertFalse(arming.isArmed(nil, now: 100))
    }

    // MARK: The press

    /// Nothing ticks here, so the buttons are never drawn as armed: the press does not ask that.
    func testAPressIsJudgedByItsOwnMomentAndNotByTheDrawing() {
        var arming = AgentArming()
        arming.update([row("a"), row("b", "r1")], now: 100)
        XCTAssertFalse(arming.press("r1", now: 100.25), "before")
        XCTAssertTrue(arming.press("r1", now: 100.5), "at")
        XCTAssertTrue(arming.press("r1", now: 130), "after")
        XCTAssertFalse(arming.isArmed("r1"), "still drawn faint")
        // The row above grows between the half second and the next press.
        arming.update([row("a", height: 111), row("b", "r1")], now: 140)
        XCTAssertFalse(arming.press("r1", now: 140.25), "the half second starts again")
        XCTAssertTrue(arming.press("r1", now: 140.5))
    }

    func testAPressOnARequestNobodyReportedStartsItsHalfSecond() {
        var arming = AgentArming()
        XCTAssertFalse(arming.press("r1", now: 100))
        XCTAssertFalse(arming.press("r1", now: 100.25), "a double click")
        XCTAssertTrue(arming.press("r1", now: 100.5))
    }

    // MARK: The look

    /// The buttons are drawn for a moment that only a change and a tick move.
    func testTheButtonsLightUpWithTheTick() {
        var arming = AgentArming()
        XCTAssertTrue(arming.isSettled, "nothing to wait for")
        arming.update([row("a", "r1")], now: 100)
        XCTAssertFalse(arming.isArmed("r1"))
        XCTAssertFalse(arming.isSettled)
        arming.tick(now: 100.25)
        XCTAssertFalse(arming.isArmed("r1"))
        arming.tick(now: 100.5)
        XCTAssertTrue(arming.isArmed("r1"))
        XCTAssertTrue(arming.isSettled)
        arming.update([row("a", "r1", height: 50.25)], now: 130)
        XCTAssertEqual(arming.lastChange, 100, "less than a point is not a move")
    }

    func testTheRuleSeesTheRowsAsTheyAreDrawn() {
        var asking = Fixture.agentSession(sessionID: "s1", state: .needsYou)
        asking.pendingPermissionID = "r1"
        let rows = AgentArming.rows([asking, Fixture.agentSession(sessionID: "s2")], heights: ["claude:s1": 96])
        XCTAssertEqual(rows, [row("claude:s1", "r1", height: 96), row("claude:s2", height: 0)])
    }
}
