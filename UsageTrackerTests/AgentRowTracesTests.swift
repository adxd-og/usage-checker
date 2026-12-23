import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O21: a decision leaves a line on its row for two seconds. The clock
/// is the test's: `fire` runs the timers in the order they were set.
@MainActor
final class AgentRowTracesTests: XCTestCase {
    private var timers: [(delay: TimeInterval, run: @MainActor () -> Void)] = []

    private func makeTraces() -> AgentRowTraces {
        AgentRowTraces(
            after: { [unowned self] delay, run in self.timers.append((delay, run)) },
            announce: { [unowned self] in self.spoken.append($0) }
        )
    }

    /// What VoiceOver was given to say, in order.
    private var spoken: [String] = []

    private func fire() { timers.removeFirst().run() }

    private let request = Fixture.heldRequest(summary: "Clear the derived data", detail: "rm -rf build", described: true)

    func testEachEndOfAHoldHasItsWordAndItsTwoSeconds() {
        XCTAssertEqual(AgentRowTraceRules.kind(.answered(.allow)), .allowed)
        XCTAssertEqual(AgentRowTraceRules.kind(.answered(.deny)), .denied)
        XCTAssertEqual(AgentRowTraceRules.kind(.expired), .backInTerminal)
        XCTAssertEqual(AgentRowTraceRules.kind(.releasedForPresence), .backInTerminal)
        XCTAssertEqual(AgentRowTraceRules.text(.allowed), "Allowed")
        XCTAssertEqual(AgentRowTraceRules.text(.denied), "Denied")
        XCTAssertEqual(AgentRowTraceRules.text(.backInTerminal), "Back in the terminal")
        for kind in [AgentRowTrace.Kind.allowed, .denied, .backInTerminal] {
            XCTAssertEqual(AgentRowTraceRules.duration(kind), 2)
        }
    }

    func testTheLineGoesWhenItsTimeIsUp() {
        let traces = makeTraces()
        traces.show(AgentRowTrace(kind: .allowed, request: request), for: "claude:s1")
        XCTAssertEqual(traces.bySession["claude:s1"]?.kind, .allowed)
        XCTAssertEqual(timers.map(\.delay), [2])
        fire()
        XCTAssertTrue(traces.bySession.isEmpty)
    }

    func testAnOlderLinesTimerDoesNotTakeAwayANewerLine() {
        let traces = makeTraces()
        traces.show(AgentRowTrace(kind: .allowed, request: request), for: "claude:s1")
        traces.show(AgentRowTrace(kind: .backInTerminal, request: request), for: "claude:s1")
        fire()
        XCTAssertEqual(traces.bySession["claude:s1"]?.kind, .backInTerminal)
        fire()
        XCTAssertNil(traces.bySession["claude:s1"])
    }

    func testEachSessionHasALineOfItsOwn() {
        let traces = makeTraces()
        traces.show(AgentRowTrace(kind: .allowed, request: request), for: "claude:s1")
        traces.show(AgentRowTrace(kind: .denied, request: request), for: "claude:s2")
        fire()
        XCTAssertNil(traces.bySession["claude:s1"])
        XCTAssertEqual(traces.bySession["claude:s2"]?.kind, .denied)
    }

    // MARK: On the row

    func testTheLineStandsWhereTheButtonsStood() {
        XCTAssertEqual(AgentRowText.foot(showsButtons: true, trace: nil), AgentRowFoot(showsButtons: true, line: nil))
        XCTAssertEqual(
            AgentRowText.foot(showsButtons: false, trace: AgentRowTrace(kind: .denied, request: request)),
            AgentRowFoot(showsButtons: false, line: "Denied")
        )
        XCTAssertEqual(AgentRowText.foot(showsButtons: false, trace: nil), AgentRowFoot(showsButtons: false, line: nil))
    }

    /// The next request of the same session came within the two seconds: its buttons are what counts.
    func testANewHoldBeatsTheLineOfTheLastOne() {
        XCTAssertEqual(
            AgentRowText.foot(showsButtons: true, trace: AgentRowTrace(kind: .allowed, request: request)),
            AgentRowFoot(showsButtons: true, line: nil)
        )
    }

    /// The command stays over "Allowed", so the row does not shrink under the pointer.
    func testTheRowKeepsShowingTheRequestItsLineIsAbout() {
        let trace = AgentRowTrace(kind: .allowed, request: request)
        let session = Fixture.agentSession(state: .working, activity: "Read notes.md")
        XCTAssertEqual(AgentRowText.heldLook(for: session, held: nil, trace: trace)?.excerpt, "rm -rf build")
        XCTAssertNil(AgentRowText.heldLook(for: session, held: nil, trace: nil))

        var next = Fixture.agentSession(state: .needsYou)
        next.pendingPermissionID = "r2"
        let second = Fixture.heldRequest(id: "r2", summary: "npm test")
        XCTAssertEqual(AgentRowText.heldLook(for: next, held: second, trace: trace)?.excerpt, "npm test")
    }

    // MARK: A jump (O25)

    func testAJumpThatDidNotLandSaysWhy() {
        XCTAssertNil(AgentRowTraceRules.kind(.landed))
        let lines: [(SessionActivator.JumpOutcome, String)] = [
            (.openedFolder(.gone), "Its terminal is gone — opened the folder"),
            (.nothingToOpen(.gone), "Its terminal is gone — nothing to open"),
            (.openedFolder(.unknown), "Its terminal isn't known — opened the folder"),
            (.nothingToOpen(.unknown), "Its terminal isn't known — nothing to open"),
            (.stayedBehind, "Its terminal did not come to the front"),
            (.withoutTab, "cmux came to the front but did not select the tab"),
        ]
        for (outcome, line) in lines {
            let traces = makeTraces()
            traces.jumpEnded(outcome, for: "claude:s1")
            let trace = traces.bySession["claude:s1"]
            XCTAssertEqual(trace.map { AgentRowTraceRules.text($0.kind) }, line)
            XCTAssertNil(trace?.request)
            XCTAssertEqual(timers.last?.delay, 6, "Finder has just covered the user's attention")
        }
    }

    func testAJumpThatLandsTakesAnOldJumpsLineAwayButNotADecisions() {
        let traces = makeTraces()
        traces.jumpEnded(.stayedBehind, for: "claude:s1")
        traces.jumpEnded(.landed, for: "claude:s1")
        XCTAssertNil(traces.bySession["claude:s1"])
        traces.show(AgentRowTrace(kind: .allowed, request: request), for: "claude:s1")
        traces.jumpEnded(.landed, for: "claude:s1")
        XCTAssertEqual(traces.bySession["claude:s1"]?.kind, .allowed)
    }

    /// The buttons still work with the terminal gone, so the line stands under them.
    func testAJumpsLineStandsUnderTheButtonsOfAHeldRequest() {
        XCTAssertEqual(
            AgentRowText.foot(showsButtons: true, trace: AgentRowTrace(kind: .openedFolder(.gone), request: nil)),
            AgentRowFoot(showsButtons: true, line: "Its terminal is gone — opened the folder")
        )
    }

    // MARK: VoiceOver

    /// The button that had the focus is gone: the words are said when their line appears, and its
    /// going is silent.
    func testTheEndOfAHoldIsSaidOnceWhenItsLineAppears() {
        let traces = makeTraces()
        for kind in [AgentRowTrace.Kind.allowed, .denied, .backInTerminal] {
            traces.show(AgentRowTrace(kind: kind, request: request), for: "claude:s1")
            fire()
        }
        XCTAssertEqual(spoken, ["Allowed", "Denied", "Back in the terminal"])
    }

    /// Another app has just come to the front, and VoiceOver says that itself.
    func testAJumpsLineIsNotSaid() {
        let traces = makeTraces()
        for outcome in [SessionActivator.JumpOutcome.openedFolder(.gone), .nothingToOpen(.unknown), .stayedBehind, .withoutTab, .landed] {
            traces.jumpEnded(outcome, for: "claude:s1")
        }
        XCTAssertEqual(spoken, [])
    }
}
