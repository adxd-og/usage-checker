import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4, the wire: a live session in `status.json`, in `brioche status
/// --json` (the file verbatim) and in MCP `get_agents` has an optional `title`. No other key
/// changes and the version stays 2.
final class AgentTitleStatusFileTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// One session with a name, one without.
    private func file() -> StatusSnapshot {
        var named = Fixture.agentSession(sessionID: "a", projectName: "Usage tracker", state: .working)
        named.name = "auth refactor"
        let summary = StatusFileWriter.AgentSummary(
            sessions: [named, Fixture.agentSession(sessionID: "b", projectName: "Orion", state: .working)]
        )
        return StatusSnapshot(
            version: StatusSnapshot.currentVersion, updatedAt: now, services: [],
            agents: StatusSnapshot.Agents(needsYou: summary.needsYou, working: summary.working, sessions: summary.sessions)
        )
    }

    func testANamedSessionHasATitleAndTheOtherHasNoKey() throws {
        XCTAssertEqual(file().agents.sessions.map(\.title), ["auth refactor", nil])
        let text = String(decoding: try StatusFile.encoder.encode(file()), as: UTF8.self)
        XCTAssertTrue(text.contains("\"title\" : \"auth refactor\""), text)
        XCTAssertEqual(text.components(separatedBy: "\"title\"").count - 1, 1, "absent, not null")
        XCTAssertFalse(text.contains("null"), text)
    }

    func testTheVersionStaysAndAFileFromBeforeStillOpens() throws {
        XCTAssertEqual(StatusSnapshot.currentVersion, 2)
        let older = #"{"version":2,"updatedAt":"2026-11-19T12:00:00Z","services":[],"agents":{"needsYou":0,"working":1,"sessions":[{"id":"claude:a","project":"Usage tracker","state":"working"}]}}"#
        let decoded = try StatusFile.decoder.decode(StatusSnapshot.self, from: Data(older.utf8))
        XCTAssertEqual(decoded.agents.sessions.first?.project, "Usage tracker")
        XCTAssertNil(decoded.agents.sessions.first?.title)
        XCTAssertEqual(try StatusFile.decoder.decode(StatusSnapshot.self, from: StatusFile.encoder.encode(file())), file())
    }

    func testGetAgentsAnswersWithTheTitle() throws {
        let line = try XCTUnwrap(MCPServer.handle(
            #"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"get_agents","arguments":{}}}"#,
            snapshot: file(), now: now
        ))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let result = try XCTUnwrap(object["result"] as? [String: Any])
        let structured = try XCTUnwrap(result["structuredContent"] as? [String: Any])
        let agents = try XCTUnwrap(structured["agents"] as? [String: Any])
        let listed = try XCTUnwrap(agents["sessions"] as? [[String: Any]])
        XCTAssertEqual(listed[0]["title"] as? String, "auth refactor")
        XCTAssertNil(listed[1]["title"])
    }
}
