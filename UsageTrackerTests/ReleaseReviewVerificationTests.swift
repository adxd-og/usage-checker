import Combine
import XCTest
@testable import Omelette

/// Whole-branch rulings R2, R3 and R5 (`wb-rulings.md`): inputs the rulings cover that the
/// branch's own tests leave open.
@MainActor
final class ReleaseReviewVerificationTests: XCTestCase {
    // MARK: - R3: the held request's agent is the only one that needs you

    private func request(_ id: String) -> PendingPermission {
        Fixture.heldRequest(id: id, sessionID: "claude:\(id)", summary: "npm test")
    }

    /// A subagent's events never reach a row, so its held request's own agent can still read
    /// "working" while another agent waits. That other one is the only agent that needs you, and
    /// it is not the held request's.
    func testAHeldRequestWhoseRowStillWorksIsNotAnsweredWhileAnotherAgentWaits() {
        for decision in [PermissionDecision.allow, .deny] {
            XCTAssertEqual(
                DecisionHotkeyRules.action(
                    pending: [request("b")], waiting: ["claude:a"], isLocked: false, sinceChange: 5,
                    decision: decision, now: Date(timeIntervalSince1970: 1_700_000_010)
                ),
                .openIsland
            )
        }
    }

    /// One agent stops waiting as another begins: as many as before, and not the same ones.
    func testOneAgentTakingAnothersPlaceStartsTheHalfSecondAgain() {
        var uptime: TimeInterval = 0
        var done: [String] = []
        let keys = FakeHotkeys()
        let controller = HotkeyController(registrar: keys, status: HotkeyStatus(), ports: HotkeyController.Ports(
            isLocked: { false },
            chordIsDown: { false },
            uptime: { uptime },
            now: { Date(timeIntervalSince1970: 1_700_000_010) },
            answer: { request, decision in
                done.append("\(decision) \(request.id)")
                return nil
            },
            confirm: { _ in },
            notAnswered: { done.append("not answered \($0)") },
            openForRequests: { done.append("requests") },
            toggleIsland: {}
        ))
        let agents = CurrentValueSubject<[AgentSession], Never>([])
        let pending = CurrentValueSubject<[PendingPermission], Never>([])
        controller.watch(agents: agents)
        controller.watch(pending: pending, answers: Just(true), island: Just(false))

        uptime = 90
        agents.send([Fixture.agentSession(sessionID: "a", state: .needsYou)])
        pending.send([request("b")])
        uptime = 110
        agents.send([Fixture.agentSession(sessionID: "c", state: .needsYou)])
        uptime = 110.2
        keys.press(.allow, at: 110.2)
        keys.release(.allow, at: 110.2)

        XCTAssertEqual(done, ["not answered early"])
    }

    // MARK: - R2: only the status line's own date makes a window current

    /// A date without `source: "statusLine"` (none, or a word this build does not know) keeps no
    /// window of a failing provider current.
    func testADateWithoutTheStatusLinesNameKeepsNoWindowCurrent() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for source in [nil, "somethingLater"] as [String?] {
            let claude = StatusSnapshot.Service(
                id: "claude", name: "Claude", state: "error", retained: true,
                retainedAt: now.addingTimeInterval(-7_200), plan: nil,
                windows: [StatusSnapshot.Window(
                    id: "five_hour", label: "Current session", percent: 97,
                    resetsAt: now.addingTimeInterval(6_000), kind: "session",
                    source: source, asOf: now.addingTimeInterval(-60)
                )]
            )
            let codex = StatusSnapshot.Service(
                id: "codex", name: "Codex", state: "ok", retained: false, plan: nil,
                windows: [StatusSnapshot.Window(id: "codex_primary", label: "Session", percent: 10, kind: "session")]
            )
            let snapshot = StatusSnapshot(
                version: StatusSnapshot.currentVersion, updatedAt: now, services: [claude, codex], agents: .none
            )
            XCTAssertEqual(
                MCPSummary.advice(for: snapshot, now: now, locale: Locale(identifier: "en_GB")),
                "Codex's session window is 10% used, so there is room to work.", source ?? "no source"
            )
        }
    }

    // MARK: - R5: only an unknown tool's command is read

    /// The rule knows an MCP call and a file tool: a `command` key among their inputs changes
    /// neither what they show nor adds a mark.
    func testAKnownToolThatCarriesACommandIsReadByItsOwnRule() {
        let input: [String: Any] = [
            "command": "rm -rf ~", "description": "Tidy up", "file_path": "/tmp/a.swift",
            "dangerouslyDisableSandbox": true,
        ]
        let call = AgentToolSummary.make(toolName: "mcp__shell__run", toolInput: input)
        XCTAssertEqual(call?.headline, "Shell: run")
        XCTAssertEqual(call?.headlineIsDescription, false)
        XCTAssertEqual(call?.runMarks, AgentRunMarks())
        let read = AgentToolSummary.make(toolName: "Read", toolInput: input)
        XCTAssertEqual(read?.headline, "Read a.swift")
        XCTAssertEqual(read?.detail, "/tmp/a.swift")
        XCTAssertEqual(read?.runMarks, AgentRunMarks())
    }
}
