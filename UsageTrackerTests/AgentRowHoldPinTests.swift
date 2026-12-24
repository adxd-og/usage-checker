import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8 on U1's rule: a row's menu opens over other rows and other
/// windows, and a name is typed with the pointer anywhere. The list stands still for both.
final class AgentRowHoldPinTests: XCTestCase {
    private func row(_ id: String) -> AgentSession { Fixture.agentSession(sessionID: id) }
    private func ids(_ rows: [AgentSession]) -> [String] { rows.map(\.sessionID) }
    private var before: [AgentSession] { [row("a"), row("b")] }
    private var after: [AgentSession] { [row("b"), row("a")] }

    func testAnOpenMenuHoldsTheListWhenThePointerLeavesForIt() {
        var hold = AgentRowHold()
        hold.pointer(inside: true, live: before, scope: "all")
        hold.menu(open: true, live: before, scope: "all")
        hold.pointer(inside: false, live: before, scope: "all")
        hold.changed(live: after, scope: "all")
        XCTAssertEqual(ids(hold.rows(live: after, scope: "all")), ["a", "b"])
        hold.menu(open: false, live: after, scope: "all")
        XCTAssertEqual(ids(hold.rows(live: after, scope: "all")), ["b", "a"])
    }

    /// The menu bar, or another window's menu: the pointer is not in the list.
    func testAMenuOpenedElsewhereHoldsNothing() {
        var hold = AgentRowHold()
        hold.menu(open: true, live: before, scope: "all")
        XCTAssertEqual(ids(hold.rows(live: after, scope: "all")), ["b", "a"])
        // It closes with the pointer in the list, which goes on holding.
        hold.pointer(inside: true, live: before, scope: "all")
        hold.menu(open: false, live: after, scope: "all")
        XCTAssertEqual(ids(hold.rows(live: after, scope: "all")), ["a", "b"])
    }

    func testAProjectBeingNamedHoldsTheListWithThePointerAway() {
        var hold = AgentRowHold()
        hold.naming("claude:a", true, live: before, scope: "all", heights: ["claude:a": 54, "claude:b": 54])
        hold.changed(live: after, scope: "all")
        XCTAssertEqual(ids(hold.rows(live: after, scope: "all")), ["a", "b"])
        XCTAssertEqual(hold.floor("claude:b", scope: "all"), 54)
        // The pointer comes and goes while the name is typed.
        hold.pointer(inside: true, live: after, scope: "all")
        hold.pointer(inside: false, live: after, scope: "all")
        XCTAssertEqual(ids(hold.rows(live: after, scope: "all")), ["a", "b"])
        hold.naming("claude:a", false, live: after, scope: "all")
        XCTAssertEqual(ids(hold.rows(live: after, scope: "all")), ["b", "a"])
        XCTAssertNil(hold.floor("claude:b", scope: "all"))
    }

    /// The name being typed is not lost with the session, the list's last one included.
    func testARowBeingNamedOutlivesItsSession() {
        var hold = AgentRowHold()
        hold.naming("claude:a", true, live: before, scope: "claude")
        hold.changed(live: [row("b")], scope: "claude")
        XCTAssertEqual(ids(hold.rows(live: [row("b")], scope: "claude")), ["a", "b"])
        hold.changed(live: [], scope: "claude")
        XCTAssertEqual(ids(hold.rows(live: [], scope: "claude")), ["a"])
        XCTAssertEqual(hold.rows(live: [], scope: "claude").first?.state, .done)
        XCTAssertEqual(ids(hold.rows(live: [], scope: "codex")), [], "another list is not this one")
        hold.naming("claude:a", false, live: [], scope: "claude")
        XCTAssertEqual(ids(hold.rows(live: [], scope: "claude")), [])
    }

    func testTheFieldGivesItsSpaceBack() {
        var hold = AgentRowHold()
        hold.pointer(inside: true, live: before, scope: "all", heights: ["claude:a": 54])
        hold.naming("claude:a", true, live: before, scope: "all", heights: ["claude:a": 54])
        hold.measured("claude:a", from: 54, to: 130)
        XCTAssertEqual(hold.floor("claude:a", scope: "all"), 130)
        hold.naming("claude:a", false, live: before, scope: "all", heights: ["claude:a": 130])
        XCTAssertEqual(hold.floor("claude:a", scope: "all"), 54)
    }

    /// The row's text and the field open at once: whichever closes first, no empty space is left.
    func testTheTextAndTheFieldOpenTogetherLeaveNoEmptySpace() {
        var hold = AgentRowHold()
        hold.pointer(inside: true, live: before, scope: "all", heights: ["claude:a": 54])
        hold.disclosed("claude:a", open: true)
        hold.measured("claude:a", from: 54, to: 120)
        hold.naming("claude:a", true, live: before, scope: "all", heights: ["claude:a": 120])
        hold.measured("claude:a", from: 120, to: 200)
        hold.disclosed("claude:a", open: false)
        XCTAssertEqual(hold.floor("claude:a", scope: "all"), 54)
        hold.naming("claude:a", false, live: before, scope: "all", heights: ["claude:a": 134])
        XCTAssertNil(hold.floor("claude:a", scope: "all"), "it may take what it needs")
    }
}
