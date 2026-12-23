import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5, the wire: a live session in `status.json` and in MCP
/// `get_agents` has an optional `reason`, and an `error` beside it. No other key changes, the
/// version stays 2, and the state is one an older reader knows.
final class TurnEndStatusFileTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// What 4.4.0 reads of the agents, written out: its keys and no others.
    private struct Reader440: Decodable {
        struct Agents: Decodable {
            let needsYou: Int
            let working: Int
            let sessions: [Session]
        }
        struct Session: Decodable {
            let id: String
            let project: String
            let state: String
            let activity: String?
            let cpuPercent: Double?
            let memoryBytes: Int?
        }
        let version: Int
        let updatedAt: Date
        let agents: Agents
    }

    /// One turn that stopped on an error, one limit that is back, one wait for agents, and one turn
    /// that finished in the usual way.
    private func file() -> StatusSnapshot {
        func row(_ id: String, _ state: AgentState, _ end: AgentTurnEnd?) -> AgentSession {
            var session = Fixture.agentSession(sessionID: id, state: state, activity: "Edit a.swift")
            session.turnEnd = end
            return session
        }
        let summary = StatusFileWriter.AgentSummary(sessions: [
            row("a", .idle, AgentTurnEnd(reason: .error, error: "server_error")),
            row("b", .needsYou, AgentTurnEnd(reason: .limitBack)),
            row("c", .working, AgentTurnEnd(reason: .background, agents: 2)),
            row("d", .done, nil),
        ])
        return StatusSnapshot(
            version: StatusSnapshot.currentVersion, updatedAt: now, services: [],
            agents: StatusSnapshot.Agents(needsYou: summary.needsYou, working: summary.working, sessions: summary.sessions)
        )
    }

    func testAReasonIsWrittenAndAnOrdinaryTurnHasNoKey() throws {
        XCTAssertEqual(file().agents.sessions.map(\.reason), ["error", "limitBack", "background", nil])
        XCTAssertEqual(file().agents.sessions.map(\.error), ["server_error", nil, nil, nil])
        let text = String(decoding: try StatusFile.encoder.encode(file()), as: UTF8.self)
        XCTAssertEqual(text.components(separatedBy: "\"reason\"").count - 1, 3, "absent, not null")
        XCTAssertFalse(text.contains("null"), text)
        XCTAssertEqual(try StatusFile.decoder.decode(StatusSnapshot.self, from: Data(text.utf8)), file())
    }

    func testAReaderOf440StillReadsTheFileAndKnowsEveryState() throws {
        XCTAssertEqual(StatusSnapshot.currentVersion, 2)
        let read = try StatusFile.decoder.decode(Reader440.self, from: StatusFile.encoder.encode(file()))
        XCTAssertEqual(read.version, 2)
        XCTAssertEqual(read.agents.needsYou, 1)
        XCTAssertEqual(read.agents.working, 1)
        XCTAssertEqual(read.agents.sessions.map(\.state), ["idle", "needsYou", "working", "done"])
        XCTAssertEqual(read.agents.sessions.map(\.activity), Array(repeating: "Edit a.swift", count: 4))
    }

    func testGetAgentsAnswersWithTheReason() throws {
        let line = try XCTUnwrap(MCPServer.handle(
            #"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"get_agents","arguments":{}}}"#,
            snapshot: file(), now: now
        ))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let result = try XCTUnwrap(object["result"] as? [String: Any])
        let structured = try XCTUnwrap(result["structuredContent"] as? [String: Any])
        let agents = try XCTUnwrap(structured["agents"] as? [String: Any])
        let listed = try XCTUnwrap(agents["sessions"] as? [[String: Any]])
        XCTAssertEqual(listed[0]["reason"] as? String, "error")
        XCTAssertEqual(listed[0]["error"] as? String, "server_error")
        XCTAssertNil(listed[3]["reason"])
    }
}
