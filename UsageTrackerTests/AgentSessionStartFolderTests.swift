import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8: a chat belongs to the folder it was started in. A live row
/// learns it from the hooks' first folder, from the chat's log and from the head of that log.
@MainActor
final class AgentSessionStartFolderTests: XCTestCase {
    private var directory: URL!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let sessionID = "37384099-5d4f-423d-ae8b-0eb0c3308aae"

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentSessionStartFolderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> AgentSessionStore {
        AgentSessionStore(historyURL: directory.appendingPathComponent("agent-sessions.jsonl"))
    }

    private func event(_ source: AgentSource = .claude, cwd: String?, log: String?) -> AgentEvent {
        AgentEvent(
            source: source, kind: .promptSubmitted, sessionID: sessionID, cwd: cwd, toolName: nil, toolSummary: nil,
            isSubagent: false, host: .none, receivedAt: t0, logSlug: log
        )
    }

    /// One Claude Code log, written five seconds ago.
    private func scanned(folder: String, line: String) throws -> AgentSession {
        let projects = directory.appendingPathComponent("projects", isDirectory: true)
        let log = projects.appendingPathComponent(folder, isDirectory: true).appendingPathComponent("\(sessionID).jsonl")
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (line + "\n").write(to: log, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: t0.addingTimeInterval(-5)], ofItemAtPath: log.path)
        return try XCTUnwrap(PassiveSessionScanner.scan(
            claudeProjects: projects, codexSessions: directory.appendingPathComponent("none"), now: t0
        ).first)
    }

    func testAClaudeHookSaysWhichLogItsChatIsIn() throws {
        let hook = try AgentEventDecoder.decode(AgentFixture.envelope(payload: AgentFixture.sessionStart))
        XCTAssertEqual(hook.logSlug, "-Users-me-Desktop-Usage-tracker")
        let codex = try AgentEventDecoder.decode(
            AgentFixture.envelope(source: "codex", payload: AgentFixture.codexHookSessionStart, transport: "hook")
        )
        XCTAssertNil(codex.logSlug)
        for path in ["", "s1.jsonl", "/tmp/s1.jsonl", "/a/projects/-tmp-alpha/s1.txt", "/a/projects/-tmp-alpha/s1/subagents/x.jsonl"] {
            let payload = #"{"session_id":"s1","hook_event_name":"Stop","transcript_path":"\#(path)"}"#
            XCTAssertNil(try AgentEventDecoder.decode(AgentFixture.envelope(payload: payload)).logSlug, path)
        }
    }

    func testARowKeepsTheFolderItsChatStartedInWhileTheAgentMovesOn() {
        let store = makeStore()
        store.apply(event(cwd: "/tmp/alpha", log: "-tmp-alpha"), now: t0)
        store.apply(event(cwd: "/tmp/alpha/scripts", log: "-tmp-alpha"), now: t0.addingTimeInterval(1))
        // An event shortened on its way names no log.
        store.apply(event(cwd: "/tmp/beta", log: nil), now: t0.addingTimeInterval(2))
        XCTAssertEqual(store.sessions.first?.cwd, "/tmp/beta")
        XCTAssertEqual(store.sessions.first?.startFolder, "/tmp/alpha")
        XCTAssertEqual(store.sessions.first?.logSlug, "-tmp-alpha")
    }

    func testAScannedRowKnowsItsLogsFolderWithAndWithoutACwd() throws {
        let row = try scanned(folder: "-tmp-alpha", line: #"{"type":"user","cwd":"/tmp/alpha"}"#)
        XCTAssertEqual(row.logSlug, "-tmp-alpha")
        XCTAssertEqual(row.startFolder, "/tmp/alpha")
        let bare = try scanned(folder: "-tmp-alpha", line: #"{"type":"mode"}"#)
        XCTAssertEqual(bare.logSlug, "-tmp-alpha")
        XCTAssertNil(bare.startFolder)
    }

    /// After a relaunch the first event can come from anywhere: the head of the log says where the
    /// chat started.
    func testAChatMetHalfwayTakesItsStartFromItsLog() throws {
        let store = makeStore()
        store.apply(event(cwd: "/tmp/alpha/scripts", log: nil), now: t0)
        XCTAssertEqual(store.sessions.first?.startFolder, "/tmp/alpha/scripts")
        store.mergePassive([try scanned(folder: "-tmp-alpha", line: #"{"type":"user","cwd":"/tmp/alpha"}"#)], now: t0)
        XCTAssertEqual(store.sessions.first?.startFolder, "/tmp/alpha")
        XCTAssertEqual(store.sessions.first?.logSlug, "-tmp-alpha")
        XCTAssertEqual(store.sessions.first?.cwd, "/tmp/alpha/scripts", "where the agent is now")
        XCTAssertEqual(store.sessions.first?.isApproximate, false)
    }
}
