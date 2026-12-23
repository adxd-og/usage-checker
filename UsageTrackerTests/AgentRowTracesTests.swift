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

    // MARK: cmux without its tab (O25): the island stays for it once in a launch

    func testTheIslandClosesAfterALandingAndAfterWordsAlreadySaid() {
        let failures: [SessionActivator.JumpOutcome] = [
            .openedFolder(.gone), .nothingToOpen(.gone), .openedFolder(.unknown), .nothingToOpen(.unknown),
            .stayedBehind,
        ]
        for said in [false, true] {
            XCTAssertTrue(AgentRowTraceRules.closesIsland(after: .landed, tabLineSaid: said))
            XCTAssertEqual(AgentRowTraceRules.closesIsland(after: .withoutTab, tabLineSaid: said), said)
            for failure in failures {
                XCTAssertFalse(AgentRowTraceRules.closesIsland(after: failure, tabLineSaid: said), "\(failure)")
            }
        }
    }

    func testCmuxWithoutItsTabKeepsTheIslandOpenOnceInALaunch() {
        let traces = makeTraces()
        XCTAssertFalse(traces.islandJumpEnded(.withoutTab, for: "claude:s1"))
        XCTAssertEqual(traces.bySession["claude:s1"]?.kind, .withoutTab)
        XCTAssertTrue(traces.islandJumpEnded(.withoutTab, for: "claude:s1"))
        XCTAssertNil(traces.bySession["claude:s1"], "as after a landing")
        XCTAssertTrue(traces.islandJumpEnded(.withoutTab, for: "codex:s2"), "once for all sessions together")
        XCTAssertNil(traces.bySession["codex:s2"])
        XCTAssertFalse(makeTraces().islandJumpEnded(.withoutTab, for: "claude:s1"), "the next launch says it again")
    }

    func testAnotherEndInBetweenNeitherUsesUpTheOneTimeNorGivesItBack() {
        let others: [SessionActivator.JumpOutcome] = [
            .openedFolder(.gone), .nothingToOpen(.unknown), .stayedBehind, .landed,
        ]
        let traces = makeTraces()
        for other in others { XCTAssertEqual(traces.islandJumpEnded(other, for: "claude:s1"), other == .landed) }
        XCTAssertFalse(traces.islandJumpEnded(.withoutTab, for: "claude:s1"), "the first of its kind")
        for other in others { XCTAssertEqual(traces.islandJumpEnded(other, for: "claude:s1"), other == .landed) }
        XCTAssertTrue(traces.islandJumpEnded(.withoutTab, for: "claude:s1"), "already said")
    }

    /// The Agents tab stays open anyway, and a banner's click has no row in sight.
    func testAJumpFromElsewhereLeavesTheIslandItsOneTime() {
        let traces = makeTraces()
        for _ in 0..<2 {
            traces.jumpEnded(.withoutTab, for: "claude:s1")
            XCTAssertEqual(traces.bySession["claude:s1"]?.kind, .withoutTab)
        }
        XCTAssertFalse(traces.islandJumpEnded(.withoutTab, for: "claude:s1"))
    }

    func testTheRowsHelpCarriesTheWordsUntilAJumpSelectsTheTab() {
        let traces = makeTraces()
        let host = AgentHostInfo(pid: 900, bundleID: "com.cmuxterm.app", tty: nil)
        let session = Fixture.agentSession(projectName: "alpha", state: .working, host: host)
        func help() -> String {
            AgentRowText.jumpHelp(for: session, missedTab: traces.missedTabs.contains(session.id))
        }
        func hint() -> String {
            AgentRowText.jumpHint(for: session, missedTab: traces.missedTabs.contains(session.id))
        }
        XCTAssertEqual(help(), "Jump to alpha")
        for _ in 0..<2 {
            _ = traces.islandJumpEnded(.withoutTab, for: session.id)
            XCTAssertEqual(help(), "Jump to alpha. Last time cmux came to the front but did not select the tab")
            XCTAssertEqual(
                hint(),
                "Brings the window running this session to the front. "
                    + "Last time cmux came to the front but did not select the tab"
            )
        }
        XCTAssertEqual(traces.missedTabs, [session.id], "only the row it happened to")
        _ = traces.islandJumpEnded(.stayedBehind, for: session.id)
        XCTAssertEqual(traces.missedTabs, [session.id])
        _ = traces.islandJumpEnded(.landed, for: session.id)
        XCTAssertEqual(help(), "Jump to alpha")
        XCTAssertEqual(hint(), "Brings the window running this session to the front")
    }
}
