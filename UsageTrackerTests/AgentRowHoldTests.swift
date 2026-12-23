import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O2: while the pointer is inside the list its order is frozen, and the
/// live order comes back when it leaves.
final class AgentRowHoldTests: XCTestCase {
    private func row(_ id: String, _ state: AgentState = .working, activity: String? = nil) -> AgentSession {
        Fixture.agentSession(sessionID: id, state: state, activity: activity)
    }

    private func ids(_ rows: [AgentSession]) -> [String] { rows.map(\.sessionID) }

    // MARK: The rule

    func testWithThePointerElsewhereTheListIsLive() {
        let live = [row("b"), row("a")]
        XCTAssertEqual(AgentRowHold.shown(live: live, frozen: [row("a"), row("b")], pointerInside: false), live)
    }

    func testUnderThePointerTheOrderStandsAndTheRowsAreLive() {
        let frozen = [row("a"), row("b"), row("c")]
        let live = [row("c", .needsYou), row("b", activity: "Edit a.swift"), row("a")]
        let shown = AgentRowHold.shown(live: live, frozen: frozen, pointerInside: true)
        XCTAssertEqual(ids(shown), ["a", "b", "c"])
        XCTAssertEqual(shown[1].activity, "Edit a.swift")
        XCTAssertEqual(shown[2].state, .needsYou, "the buttons appear where the row already is")
    }

    func testANewRowGoesUnderTheOnesThatStand() {
        let shown = AgentRowHold.shown(live: [row("new", .needsYou), row("a")], frozen: [row("a")], pointerInside: true)
        XCTAssertEqual(ids(shown), ["a", "new"])
    }

    /// Nothing slides up under a click, and there is nothing to press on a session that ended.
    func testARowThatLeftKeepsItsPlaceWithNothingToPress() {
        var asking = row("gone", .needsYou)
        asking.pendingPermissionID = "r1"
        asking.attention = .plan
        let shown = AgentRowHold.shown(live: [row("a")], frozen: [asking, row("a")], pointerInside: true)
        XCTAssertEqual(ids(shown), ["gone", "a"])
        XCTAssertEqual(shown[0].state, .done)
        XCTAssertNil(shown[0].pendingPermissionID)
        XCTAssertNil(shown[0].attention)
    }

    func testAnEmptyListIsEmpty() {
        XCTAssertEqual(AgentRowHold.shown(live: [], frozen: [row("a")], pointerInside: true), [])
    }

    // MARK: A visit of the pointer

    func testTheOrderIsHeldFromThePointersArrivalToItsLeaving() {
        var hold = AgentRowHold()
        hold.pointer(inside: true, live: [row("a"), row("b")], scope: "all")
        hold.changed(live: [row("b"), row("new"), row("a")], scope: "all")
        XCTAssertEqual(ids(hold.rows(live: [row("b"), row("new"), row("a")], scope: "all")), ["a", "b", "new"])
        // The row that joined under the pointer keeps its place too.
        hold.changed(live: [row("new"), row("b")], scope: "all")
        XCTAssertEqual(ids(hold.rows(live: [row("new"), row("b")], scope: "all")), ["a", "b", "new"])
        // One that comes back is itself again.
        let back = hold.rows(live: [row("a"), row("new"), row("b")], scope: "all")
        XCTAssertEqual(back.first?.state, .working)
        hold.pointer(inside: false, live: [row("new"), row("b")], scope: "all")
        XCTAssertEqual(ids(hold.rows(live: [row("new"), row("b")], scope: "all")), ["new", "b"])
    }

    func testASecondArrivalDoesNotFreezeAnotherOrder() {
        var hold = AgentRowHold()
        hold.pointer(inside: true, live: [row("a"), row("b")], scope: "all")
        hold.pointer(inside: true, live: [row("b"), row("a")], scope: "all")
        XCTAssertEqual(ids(hold.rows(live: [row("b"), row("a")], scope: "all")), ["a", "b"])
    }

    /// A keyboard move to a provider's page changes the list under a pointer that has not moved.
    func testAnotherListIsNeverShownInTheFrozenOrderOfThisOne() {
        var hold = AgentRowHold()
        hold.pointer(inside: true, live: [row("a"), row("b")], scope: "all")
        XCTAssertEqual(ids(hold.rows(live: [row("b")], scope: "claude")), ["b"])
        hold.changed(live: [row("b"), row("c")], scope: "claude")
        XCTAssertEqual(ids(hold.rows(live: [row("c"), row("b")], scope: "claude")), ["b", "c"], "frozen anew")
    }

    func testTheScopeIsTheWholeListOrOneAgents() {
        let codex = Fixture.agentSession(source: .codex)
        XCTAssertEqual(AgentsSection.scope([codex], grouped: true), "all")
        XCTAssertEqual(AgentsSection.scope([codex], grouped: false), "codex")
        XCTAssertEqual(AgentsSection.scope([], grouped: false), "")
    }

    /// The pointer rests on the Agents tab's list, and the filter is moved to Codex without it.
    func testASessionTheFilterHidesIsNotDrawnAsDoneAndComesBackAsItself() {
        var asking = row("asking", .needsYou)
        asking.pendingPermissionID = "r1"
        let codex = Fixture.agentSession(sessionID: "c1", source: .codex, state: .working)
        let all = AgentsHistoryView.listScope(nil)
        let codexOnly = AgentsHistoryView.listScope(.codex)
        var hold = AgentRowHold()
        hold.pointer(inside: true, live: [asking, codex], scope: all)

        XCTAssertEqual(hold.rows(live: [codex], scope: codexOnly), [codex], "from the first frame")
        hold.changed(live: [codex], scope: codexOnly)
        XCTAssertEqual(hold.rows(live: [codex], scope: codexOnly), [codex])

        hold.changed(live: [asking, codex], scope: all)
        XCTAssertEqual(hold.rows(live: [asking, codex], scope: all), [asking, codex])
    }

    func testEachChoiceOfTheFilterIsAListOfItsOwn() {
        XCTAssertEqual(AgentsHistoryView.listScope(nil), "all")
        XCTAssertEqual(AgentsHistoryView.listScope(.claude), "claude")
        XCTAssertEqual(AgentsHistoryView.listScope(.codex), "codex")
    }

    // MARK: Heights: a row may grow under the pointer, and does not shrink

    func testARowKeepsItsSpaceUntilThePointerLeaves() {
        var hold = AgentRowHold()
        let live = [row("a"), row("b")]
        XCTAssertNil(hold.floor("claude:a", scope: "all"), "nothing is held while the pointer is elsewhere")
        hold.pointer(inside: true, live: live, scope: "all", heights: ["claude:a": 120, "claude:b": 54])
        // Two seconds after Allow its block goes, and the row alone would be 54 pt.
        hold.measured("claude:a", from: 120, to: 54)
        XCTAssertEqual(hold.floor("claude:a", scope: "all"), 120)
        hold.pointer(inside: false, live: live, scope: "all")
        XCTAssertNil(hold.floor("claude:a", scope: "all"))
    }

    /// A new request is seen: its row grows, step by step as it is animated, and keeps that height.
    func testARowGrowsUnderThePointerAndKeepsWhatItGrewTo() {
        var hold = AgentRowHold()
        hold.pointer(inside: true, live: [row("a")], scope: "all", heights: ["claude:a": 54])
        hold.measured("claude:a", from: 54, to: 90)
        hold.measured("claude:a", from: 90, to: 120)
        XCTAssertEqual(hold.floor("claude:a", scope: "all"), 120)
        hold.measured("claude:new", from: nil, to: 60)
        XCTAssertEqual(hold.floor("claude:new", scope: "all"), 60, "a row that joined under the pointer too")
    }

    /// Opening and closing the text is the user's own act: the row goes back with it.
    func testAClosedTextGivesItsSpaceBack() {
        var hold = AgentRowHold()
        hold.pointer(inside: true, live: [row("a")], scope: "all", heights: ["claude:a": 120])
        hold.disclosed("claude:a", open: true)
        hold.measured("claude:a", from: 120, to: 260)
        XCTAssertEqual(hold.floor("claude:a", scope: "all"), 260)
        hold.disclosed("claude:a", open: false)
        hold.measured("claude:a", from: 260, to: 150)
        XCTAssertEqual(hold.floor("claude:a", scope: "all"), 120)
    }

    func testATextOpenedBeforeThePointerCameClosesToo() {
        var hold = AgentRowHold()
        hold.pointer(inside: true, live: [row("a")], scope: "all", heights: ["claude:a": 260])
        hold.disclosed("claude:a", open: false)
        XCTAssertNil(hold.floor("claude:a", scope: "all"))
    }

    func testAnotherListStartsWithTheHeightsItHas() {
        var hold = AgentRowHold()
        hold.pointer(inside: true, live: [row("a"), row("b")], scope: "all", heights: ["claude:a": 120, "claude:b": 54])
        XCTAssertNil(hold.floor("claude:a", scope: "codex"))
        hold.changed(live: [row("b")], scope: "codex", heights: ["claude:b": 60])
        XCTAssertNil(hold.floor("claude:a", scope: "codex"))
        XCTAssertEqual(hold.floor("claude:b", scope: "codex"), 60)
    }
}
