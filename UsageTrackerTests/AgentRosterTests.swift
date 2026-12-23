import Combine
import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O16: the island's body needs to know which agents have sessions and
/// which of them wait, and redraws for nothing else.
@MainActor
final class AgentRosterTests: XCTestCase {
    private var directory: URL!
    private var store: AgentSessionStore!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentRosterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = AgentSessionStore(historyURL: directory.appendingPathComponent("agent-sessions.jsonl"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func send(_ kind: AgentEvent.Kind, _ id: String = "s1", source: AgentSource = .claude, summary: String? = nil) {
        store.apply(AgentEvent(
            source: source, kind: kind, sessionID: id, cwd: nil, toolName: "Edit", toolSummary: summary,
            isSubagent: false, host: .none, receivedAt: t0
        ), now: t0)
    }

    private func publishes(during work: () -> Void) -> Int {
        var count = 0
        let watch = store.roster.objectWillChange.sink { count += 1 }
        defer { watch.cancel() }
        work()
        return count
    }

    func testAWorkingAgentsEventsDoNotReachTheIslandsBody() {
        send(.promptSubmitted)
        XCTAssertEqual(publishes { for i in 0..<20 { send(.toolStarted, summary: "Edit \(i).swift") } }, 0)
        XCTAssertEqual(store.roster.present, [.claude])
        XCTAssertEqual(store.roster.waiting, [])
    }

    func testAWaitAndItsEndAreOnePublishEach() {
        send(.promptSubmitted)
        XCTAssertEqual(publishes { send(.permissionRequested, summary: "Edit a.swift") }, 1)
        XCTAssertEqual(store.roster.waiting, [.claude])
        send(.promptSubmitted, "s2")
        XCTAssertEqual(publishes { send(.permissionRequested, "s2", summary: "Edit b.swift") }, 0, "Claude already waits")
        XCTAssertEqual(publishes { send(.stop); send(.stop, "s2") }, 1)
        XCTAssertEqual(store.roster.waiting, [])
    }

    func testAnAgentsFirstAndLastSessionArePublished() {
        XCTAssertEqual(publishes { send(.sessionStart, source: .codex) }, 1)
        XCTAssertEqual(store.roster.present, [.codex])
        XCTAssertEqual(publishes { send(.sessionEnd, source: .codex) }, 1)
        XCTAssertEqual(store.roster.present, [])
    }

    func testTheCardListsEverySessionOrOneAgents() {
        let claude = Fixture.agentSession(sessionID: "a", source: .claude)
        let codex = Fixture.agentSession(sessionID: "b", source: .codex)
        XCTAssertEqual(IslandAgentsCard.sessions([claude, codex], source: nil), [claude, codex])
        XCTAssertEqual(IslandAgentsCard.sessions([claude, codex], source: .codex), [codex])
    }
}
