import XCTest
@testable import Omelette

/// The 4.5 release's fix list (`release-4.5-fix-rulings.md`, G1 row 9, tester finding F1): where the
/// notice of a call the helper cut must not stand in for the call, and the order of events the branch's
/// tests leave open. Each session is built from the hooks as they arrive, with nothing holding them.
@MainActor
final class ReleaseFixListVerification2Tests: XCTestCase {
    private let fm = FileManager.default
    private let now = Date(timeIntervalSince1970: 1_788_003_600)
    private var root: URL!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory
            .appendingPathComponent("ReleaseFixListVerification2Tests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    private var notice: String { AgentToolSummary.truncationNotice }

    /// A command of blanks the helper had to cut: nothing of it shows.
    private var cutToNothing: String {
        let blanks = String(repeating: " ", count: AgentToolSummary.maxDetailLength)
        return #""tool_name":"Bash","tool_input":{"command":"\#(blanks)","_omelette_truncated":true}"#
    }

    private func session(after payloads: [String], source: String = "claude") throws -> AgentSession {
        let store = AgentSessionStore(historyURL: root.appendingPathComponent("\(UUID().uuidString).jsonl"))
        for payload in payloads {
            let line = AgentFixture.envelope(
                source: source, payload: payload, transport: source == "codex" ? "hook" : nil
            )
            store.apply(try AgentEventDecoder.decode(line), now: now)
        }
        return try XCTUnwrap(store.sessions.first)
    }

    private func lines(of session: AgentSession) -> [String] {
        [
            AgentRowText.rowSubtitle(for: session, providerTab: false, now: now),
            AgentRowText.subtitle(for: session),
        ]
    }

    /// Such a call's detail is the notice alone too, having no more to show than its one line.
    func testACutCallThatStillShowsSomethingSaysThatAndNotTheNotice() throws {
        let calls = [
            (#""tool_name":"Bash","tool_input":{"command":"rm -rf build","_omelette_truncated":true}"#, "rm -rf build"),
            (#""tool_name":"Grep","tool_input":{"pattern":"TODO","_omelette_truncated":true}"#, "Grep TODO"),
        ]
        for (call, shown) in calls {
            let session = try session(after: [AgentFixture.claude("PermissionRequest", extra: call)])
            XCTAssertEqual(session.state, .needsYou)
            XCTAssertEqual(session.activityDetail, notice, "the case under test: \(shown)")

            XCTAssertEqual(UsageNotifier.needsYouBanner(for: session).body, shown)
            XCTAssertEqual(lines(of: session), [shown, shown])
            XCTAssertEqual(AgentRowText.badgedSubtitle(for: session, now: now), shown)
            let spoken = AgentRowText.accessibilityLabel(for: session, now: now)
            XCTAssertTrue(spoken.contains(shown), spoken)
            XCTAssertFalse(spoken.contains(notice), spoken)
        }
    }

    /// The notice is what a session waits on. A call nobody had to approve leaves a working row that
    /// says it works, and a finished one that says it is done.
    func testTheNoticeOfACutCallIsNoLineOfAWorkingOrAFinishedSession() throws {
        let running = [
            AgentFixture.sessionStart, AgentFixture.userPromptSubmit,
            AgentFixture.claude("PreToolUse", extra: cutToNothing),
        ]
        for (payloads, word) in [(running, "Working"), (running + [AgentFixture.stop], "Done")] {
            let session = try session(after: payloads)

            XCTAssertEqual(lines(of: session), [word, word])
            let spoken = AgentRowText.accessibilityLabel(for: session, now: now)
            XCTAssertFalse(spoken.contains(notice), spoken)
            let published = StatusFileWriter.AgentSummary(sessions: [session]).sessions
            XCTAssertEqual(published.map(\.activity), [nil], word)
        }
        let finished = try session(after: running + [AgentFixture.stop])
        XCTAssertEqual(AgentNotificationRules.doneBody(for: finished), "1 turn")
    }

    /// Hooks are async and one can be lost: the request can be the first word of its call.
    func testACutPermissionRequestWithNoStartBeforeItSaysItWasCut() throws {
        let sessions = [
            try session(after: [
                AgentFixture.userPromptSubmit, AgentFixture.preToolUseBash, AgentFixture.postToolUseBash,
                AgentFixture.claude("PermissionRequest", extra: cutToNothing),
            ]),
            try session(after: [
                AgentFixture.codexHookPreToolUseBash,
                AgentFixture.codexHook("PermissionRequest", extra: cutToNothing),
            ], source: "codex"),
        ]
        for session in sessions {
            XCTAssertEqual(session.state, .needsYou)
            XCTAssertEqual(UsageNotifier.needsYouBanner(for: session).body, notice, "\(session.source)")
            XCTAssertEqual(lines(of: session), [notice, notice], "\(session.source)")
        }
    }
}
