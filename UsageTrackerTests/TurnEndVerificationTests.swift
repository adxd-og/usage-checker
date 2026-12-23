import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5 and the session's ruling that only the status word
/// `completed` ends a background task: inputs and arrivals the package's tests do not send, from
/// the payload Claude Code writes to the row, the banner and `status.json`.
@MainActor
final class TurnEndVerificationTests: XCTestCase {
    nonisolated(unsafe) private var directory: URL!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TurnEndVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> AgentSessionStore {
        AgentSessionStore(historyURL: directory.appendingPathComponent("\(UUID().uuidString).jsonl"))
    }

    private func decode(_ payload: String, stamped seconds: TimeInterval = 0) throws -> AgentEvent {
        try AgentEventDecoder.decode(AgentFixture.envelope(
            payload: payload, receivedAt: t0.timeIntervalSince1970 + seconds
        ))
    }

    private func send(_ payload: String, at seconds: TimeInterval, to store: AgentSessionStore) throws {
        store.apply(try decode(payload, stamped: seconds), now: t0.addingTimeInterval(seconds))
    }

    /// Claude Code's documentation lists no values for `status`; a task is over only when the word
    /// is exactly `completed`, so another case, another type or no word at all still holds the row.
    func testOnlyTheExactWordCompletedEndsABackgroundTask() throws {
        let statuses = [
            #""Completed""#, #""COMPLETED""#, #""completed ""#, "1", "true", "null", #""running""#,
        ]
        let running = statuses.map { #"{"type":"subagent","status":\#($0)}"# } + [#"{"type":"subagent"}"#]
        let tasks = (running + [#"{"type":"subagent","status":"completed"}"#]).joined(separator: ",")

        let store = makeStore()
        try send(CapturedTurn.prompt, at: 1, to: store)
        try send(CapturedTurn.plainStop(message: "ok", tasks: "[\(tasks)]"), at: 5, to: store)

        XCTAssertEqual(store.sessions.first?.state, .working)
        XCTAssertEqual(store.sessions.first?.turnEnd, AgentTurnEnd(reason: .background, agents: 8))
    }

    /// The error's name is the agent's text and goes into `status.json`: nothing but a word such
    /// as Claude Code writes gets from the payload to the row, the banner or the file.
    func testAHostileErrorNameReachesNeitherTheRowNorTheBannerNorTheFile() throws {
        let hostile = [
            #""\u001b]0;owned\u0007""#, #""\u202Erate_limit""#, #""server_error\nrate_limit""#,
            #""\#(String(repeating: "a", count: 10_000))""#, #""""#, "529", #"{"type":"overloaded_error"}"#,
            #"["rate_limit"]"#,
        ]
        for raw in hostile {
            let store = makeStore()
            try send(CapturedTurn.prompt, at: 1, to: store)
            try send(
                AgentFixture.claude(
                    "StopFailure", sessionID: CapturedTurn.sessionID, cwd: CapturedTurn.cwd, extra: #""error":\#(raw)"#
                ),
                at: 5, to: store
            )
            let row = try XCTUnwrap(store.sessions.first)
            XCTAssertEqual(row.turnEnd, AgentTurnEnd(reason: .error, error: "unknown"), String(raw.prefix(40)))
            XCTAssertEqual(AgentNotificationRules.stoppedBody(for: row), "Stopped: error", String(raw.prefix(40)))
            let written = StatusFileWriter.AgentSummary(sessions: store.sessions).sessions.first
            XCTAssertEqual(written?.error, "unknown", String(raw.prefix(40)))
        }
    }

    /// After a relaunch of Brioche the first word of a running session can be the end of its turn:
    /// the row is made, and the banner the spec promises is still sent.
    func testASessionNeverSeenBeforeGetsItsRowAndItsBanner() throws {
        let failed = makeStore()
        var stopped: [String?] = []
        failed.onStopped = { stopped.append(AgentNotificationRules.stoppedBody(for: $0)) }
        try send(DocumentedTurn.failed("billing_error"), at: 5, to: failed)
        XCTAssertEqual(failed.sessions.first?.state, .idle)
        XCTAssertEqual(failed.sessions.first?.turnEnd, AgentTurnEnd(reason: .error, error: "billing_error"))
        XCTAssertEqual(stopped, ["Stopped: billing problem"])

        let slept = makeStore()
        var asked: [String] = []
        slept.onNeedsYou = { asked.append(UsageNotifier.needsYouBanner(for: $0).body) }
        try send(DocumentedTurn.notice("quota_auto_resume_stale"), at: 5, to: slept)
        XCTAssertEqual(slept.sessions.first?.state, .needsYou)
        XCTAssertEqual(asked, ["Limit is back · press Enter"])
    }

    /// "One banner": the same failure said again, with the row changed in another way meanwhile
    /// (the shell moved to another folder), sends none.
    func testTheSameFailureSaidAgainFromAnotherFolderSendsNoSecondBanner() throws {
        let store = makeStore()
        var stopped = 0
        store.onStopped = { _ in stopped += 1 }
        func failed(in cwd: String) -> String {
            AgentFixture.claude(
                "StopFailure", sessionID: CapturedTurn.sessionID, cwd: cwd, extra: #""error":"server_error""#
            )
        }
        try send(CapturedTurn.prompt, at: 1, to: store)
        try send(failed(in: CapturedTurn.cwd), at: 5, to: store)
        try send(failed(in: "/Users/tester/elsewhere"), at: 6, to: store)

        XCTAssertEqual(store.sessions.first?.cwd, "/Users/tester/elsewhere", "the row did change")
        XCTAssertEqual(stopped, 1)
    }
}
