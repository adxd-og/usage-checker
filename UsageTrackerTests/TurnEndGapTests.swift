import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5, the gaps: each test says what should happen, from the payload
/// Claude Code sends to the row, and is marked as a known failure. The commit that closes a gap
/// deletes that line; a marked test that passes fails the run.
@MainActor
final class TurnEndGapTests: XCTestCase {
    nonisolated(unsafe) private var directory: URL!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TurnEndGapTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> AgentSessionStore {
        AgentSessionStore(historyURL: directory.appendingPathComponent("agent-sessions.jsonl"))
    }

    /// One payload as the helper wraps it, stamped at `stamped` and arriving at `seconds`.
    private func send(
        _ payload: String, at seconds: TimeInterval, stamped: TimeInterval? = nil, to store: AgentSessionStore
    ) throws {
        let line = AgentFixture.envelope(
            payload: payload, receivedAt: t0.timeIntervalSince1970 + (stamped ?? seconds)
        )
        store.apply(try AgentEventDecoder.decode(line), now: t0.addingTimeInterval(seconds))
    }

    func testATurnThatStopsOnALimitDoesNotStayWorking() throws {
        XCTExpectFailure("StopFailure is an unknown event")
        let store = makeStore()
        try send(CapturedTurn.prompt, at: 1, to: store)
        try send(DocumentedTurn.failed("rate_limit"), at: 5, to: store)
        XCTAssertEqual(store.sessions.first?.state, .idle)
    }

    func testAnInterruptedTurnDoesNotStayWorking() throws {
        XCTExpectFailure("Interrupt is an unknown event")
        let store = makeStore()
        try send(CapturedTurn.prompt, at: 1, to: store)
        try send(DocumentedTurn.interrupt(), at: 5, to: store)
        XCTAssertEqual(store.sessions.first?.state, .idle)
    }

    func testALimitThatResetWhileTheMacSleptNeedsYou() throws {
        XCTExpectFailure("the notice that Claude Code waits for Enter is unknown")
        let store = makeStore()
        try send(CapturedTurn.prompt, at: 1, to: store)
        try send(DocumentedTurn.failed("rate_limit"), at: 5, to: store)
        try send(DocumentedTurn.notice("quota_auto_resume_stale"), at: 9_000, to: store)
        XCTAssertEqual(store.sessions.first?.state, .needsYou)
    }

    /// The idle notice stands for whatever turned the row idle before the reset. Claude Code says it
    /// sends none while it waits for a limit.
    func testATurnThatWentOnAfterTheResetIsWorking() throws {
        XCTExpectFailure("the notice that Claude Code went on is unknown")
        let store = makeStore()
        try send(CapturedTurn.prompt, at: 1, to: store)
        try send(DocumentedTurn.failed("rate_limit"), at: 5, to: store)
        try send(DocumentedTurn.notice("idle_prompt"), at: 65, to: store)
        try send(DocumentedTurn.notice("quota_auto_resume_fired"), at: 9_000, to: store)
        XCTAssertEqual(store.sessions.first?.state, .working)
    }

    func testATurnWithABackgroundAgentLeftIsNotFinished() throws {
        XCTExpectFailure("the background tasks of a Stop are not read")
        let store = makeStore()
        var finished = 0
        store.onDone = { _ in finished += 1 }
        try send(CapturedTurn.agentPrompt, at: 1, to: store)
        try send(CapturedTurn.agentStop, at: 5, to: store)
        XCTAssertEqual(store.sessions.first?.state, .working)
        XCTAssertEqual(finished, 0)
    }

    func testAToolEventFromBeforeTheStopDoesNotWakeTheRow() throws {
        XCTExpectFailure("the helper's stamp is not compared")
        let store = makeStore()
        let tool = AgentFixture.claude(
            "PostToolUse", sessionID: CapturedTurn.sessionID, cwd: CapturedTurn.cwd,
            extra: #""tool_name":"Bash","tool_input":{"command":"swift build"},"tool_use_id":"toolu_01""#
        )
        try send(CapturedTurn.prompt, at: 1, to: store)
        try send(CapturedTurn.stop, at: 5, to: store)
        try send(tool, at: 6, stamped: 4, to: store)
        XCTAssertEqual(store.sessions.first?.state, .done)
    }

    /// The eight events of 4.4.0 with the failed turn and the three limit notices beside them,
    /// written out by hand: what Claude Code 2.1.78 and later may be given.
    func testSettingsWithTheNewerHooksKeepAllowAndDeny() throws {
        XCTExpectFailure("one event more than the template reads as an older build's")
        let helper = "/Users/tester/Library/Application Support/UsageTracker/bin/omelette-hook"
        let quiet: [String: Any] = ["type": "command", "command": "'\(helper)'", "async": true]
        let waits: [String: Any] = ["type": "command", "command": "'\(helper)'", "timeout": 150]
        func group(_ matcher: String, _ entry: [String: Any]) -> [String: Any] {
            ["matcher": matcher, "hooks": [entry]]
        }
        var hooks: [String: Any] = ["PermissionRequest": [group("", waits)]]
        for event in [
            "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "SessionEnd", "StopFailure",
        ] {
            hooks[event] = [group("", quiet)]
        }
        hooks["Notification"] = [
            "permission_prompt", "idle_prompt",
            "quota_auto_resume_fired", "quota_auto_resume_stale", "quota_auto_resume_disabled",
        ].map { group($0, quiet) }
        let url = directory.appendingPathComponent("settings.json")
        try JSONSerialization.data(withJSONObject: ["hooks": hooks]).write(to: url)

        let status = AgentHooksInstaller.claudeStatus(settingsURL: url, helperPath: helper)
        XCTAssertEqual(status, .installed)
        XCTAssertTrue(PermissionBroker.featureIsUsable(
            settingEnabled: true, claudeHooks: status,
            codexHooks: .notInstalled, codexTrust: .awaitingTrust(untrusted: [])
        ))
    }
}
