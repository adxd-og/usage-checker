import Combine
import XCTest
@testable import Omelette

@MainActor
final class AgentSessionStoreTests: XCTestCase {
    private var directory: URL!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentSessionStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var historyURL: URL { directory.appendingPathComponent("agent-sessions.jsonl") }

    private func makeStore() -> AgentSessionStore {
        AgentSessionStore(historyURL: historyURL)
    }

    private func event(
        _ kind: AgentEvent.Kind,
        source: AgentSource = .claude,
        sessionID: String = "s1",
        cwd: String? = "/Users/tester/Projects/alpha",
        toolName: String? = nil,
        toolSummary: String? = nil,
        toolDetail: String? = nil,
        attention: AgentAttention? = nil,
        isSubagent: Bool = false,
        pid: Int32? = nil,
        startSource: String? = nil
    ) -> AgentEvent {
        AgentEvent(
            source: source,
            kind: kind,
            sessionID: sessionID,
            cwd: cwd,
            toolName: toolName,
            toolSummary: toolSummary,
            toolDetail: toolDetail,
            attention: attention,
            isSubagent: isSubagent,
            host: AgentHostInfo(pid: pid, bundleID: nil, tty: nil),
            receivedAt: t0,
            startSource: startSource
        )
    }

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    // MARK: - The transition table

    func testEveryClaudeTransition() {
        let cases: [(AgentEvent.Kind, AgentState)] = [
            (.sessionStart, .idle),
            (.promptSubmitted, .working),
            (.toolStarted, .working),
            (.toolFinished, .working),
            (.permissionRequested, .needsYou),
            (.notificationPermission, .needsYou),
            (.notificationIdle, .idle),
            (.stop, .done),
        ]
        for (kind, expected) in cases {
            let store = makeStore()
            store.apply(event(.sessionStart), now: t0)
            store.apply(event(kind), now: at(10))
            XCTAssertEqual(store.sessions.first?.state, expected, "\(kind) must land in \(expected)")
        }
    }

    func testCodexTurnCompleteFinishesTheSession() {
        let store = makeStore()
        store.apply(event(.codexTurnComplete, source: .codex, sessionID: "t1"), now: t0)
        XCTAssertEqual(store.sessions.first?.state, .done)
        XCTAssertEqual(store.sessions.first?.source, .codex)
        XCTAssertEqual(store.sessions.first?.id, "codex:t1")
    }

    func testSessionEndRemovesTheSession() {
        let store = makeStore()
        store.apply(event(.sessionStart), now: t0)
        store.apply(event(.promptSubmitted), now: at(1))
        store.apply(event(.sessionEnd), now: at(2))
        XCTAssertTrue(store.sessions.isEmpty)
    }

    func testSessionEndForAnUnknownSessionIsHarmless() {
        let store = makeStore()
        store.apply(event(.sessionEnd, sessionID: "never-seen"), now: t0)
        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertEqual(store.lastEventAt, t0)
    }

    // MARK: - Ignore rules

    func testSubagentEventsAreIgnoredEntirely() {
        let store = makeStore()
        store.apply(event(.sessionStart, sessionID: "sub", isSubagent: true), now: t0)
        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertNil(store.lastEventAt, "an ignored event is not activity")
    }

    func testASubagentEventNeverDisturbsItsParentSession() {
        let store = makeStore()
        store.apply(event(.promptSubmitted), now: t0)
        store.apply(event(.stop, isSubagent: true), now: at(5))
        XCTAssertEqual(store.sessions.first?.state, .working)
        XCTAssertEqual(store.sessions.first?.lastEventAt, t0)
    }

    func testAnUnknownKindOnlyRefreshesActivity() {
        let store = makeStore()
        store.apply(event(.promptSubmitted), now: t0)
        store.apply(event(.toolStarted, toolSummary: "Bash: xcodegen generate"), now: at(5))
        store.apply(event(.unknown("PreCompact")), now: at(60))

        let session = try? XCTUnwrap(store.sessions.first)
        XCTAssertEqual(session?.state, .working)
        XCTAssertEqual(session?.stateSince, t0, "an unknown event is not a state change")
        XCTAssertEqual(session?.activity, "Bash: xcodegen generate")
        XCTAssertEqual(session?.lastEventAt, at(5), "nothing on the row changed: its time comes with the next publish")
        XCTAssertEqual(store.lastEventAt, at(60))
    }

    func testAnUnknownKindDoesNotInventASession() {
        let store = makeStore()
        store.apply(event(.unknown("PreCompact"), sessionID: "never-seen"), now: t0)
        XCTAssertTrue(store.sessions.isEmpty, "we know nothing about this session but its id")
    }

    // MARK: - stateSince

    func testStateSinceMovesOnlyWhenTheStateChanges() {
        let store = makeStore()
        store.apply(event(.promptSubmitted), now: t0)
        store.apply(event(.toolStarted), now: at(30))
        store.apply(event(.toolFinished), now: at(60))
        XCTAssertEqual(store.sessions.first?.stateSince, t0, "still working — the clock keeps running")

        store.apply(event(.stop), now: at(90))
        XCTAssertEqual(store.sessions.first?.stateSince, at(90))
        XCTAssertEqual(store.sessions.first?.state, .done)
    }

    // MARK: - Activity

    func testAPromptClearsTheActivityAndAToolSetsIt() {
        let store = makeStore()
        store.apply(event(.toolStarted, toolName: "Bash", toolSummary: "Bash: git status"), now: t0)
        XCTAssertEqual(store.sessions.first?.activity, "Bash: git status")

        store.apply(event(.promptSubmitted), now: at(5))
        XCTAssertNil(store.sessions.first?.activity, "a new prompt is a new subject")

        store.apply(event(.permissionRequested, toolSummary: "Bash: rm -rf build"), now: at(6))
        XCTAssertEqual(store.sessions.first?.activity, "Bash: rm -rf build")
    }

    func testPostToolUseKeepsTheActivityItHasNoSummaryFor() {
        let store = makeStore()
        store.apply(event(.toolStarted, toolSummary: "Read: PopoverView.swift"), now: t0)
        store.apply(event(.toolFinished, toolName: "Read", toolSummary: nil), now: at(1))
        XCTAssertEqual(store.sessions.first?.activity, "Read: PopoverView.swift")
    }

    // MARK: - Counters

    func testTurnsCountPromptsAndNothingElse() {
        let store = makeStore()
        store.apply(event(.sessionStart), now: t0)
        store.apply(event(.promptSubmitted), now: at(1))
        store.apply(event(.toolStarted), now: at(2))
        store.apply(event(.stop), now: at(3))
        store.apply(event(.promptSubmitted), now: at(4))
        XCTAssertEqual(store.sessions.first?.turns, 2)
    }

    func testNeedsYouCountsEpisodesNotEvents() {
        let store = makeStore()
        store.apply(event(.permissionRequested), now: t0)
        store.apply(event(.notificationPermission), now: at(1)) // same episode, the fallback fired too
        XCTAssertEqual(store.sessions.first?.needsYouCount, 1)

        store.apply(event(.toolStarted), now: at(2))
        store.apply(event(.permissionRequested), now: at(3))
        XCTAssertEqual(store.sessions.first?.needsYouCount, 2)
    }

    func testStoreLevelCounts() {
        let store = makeStore()
        store.apply(event(.permissionRequested, sessionID: "a"), now: t0)
        store.apply(event(.promptSubmitted, sessionID: "b"), now: at(1))
        store.apply(event(.promptSubmitted, sessionID: "c"), now: at(2))
        store.apply(event(.stop, sessionID: "d"), now: at(3))

        XCTAssertEqual(store.needsYouCount, 1)
        XCTAssertEqual(store.workingCount, 2)
    }

    // MARK: - Callbacks

    func testNeedsYouFiresOncePerEpisode() {
        let store = makeStore()
        var fired: [String] = []
        store.onNeedsYou = { fired.append($0.id) }

        store.apply(event(.permissionRequested), now: t0)
        store.apply(event(.notificationPermission), now: at(1))
        XCTAssertEqual(fired, ["claude:s1"], "one prompt, one notification")

        store.apply(event(.toolStarted), now: at(2))
        store.apply(event(.permissionRequested), now: at(3))
        XCTAssertEqual(fired, ["claude:s1", "claude:s1"], "leaving and re-entering is a new episode")
    }

    func testDoneFiresOncePerEpisodeAndCarriesTheSession() {
        let store = makeStore()
        var done: [AgentSession] = []
        store.onDone = { done.append($0) }

        store.apply(event(.promptSubmitted), now: t0)
        store.apply(event(.stop), now: at(1))
        store.apply(event(.stop), now: at(2))
        XCTAssertEqual(done.count, 1)
        XCTAssertEqual(done.first?.id, "claude:s1")
        XCTAssertEqual(done.first?.projectName, "Projects / alpha")
        XCTAssertEqual(done.first?.turns, 1)
    }

    func testNoCallbackFiresForAStateThatDidNotChange() {
        let store = makeStore()
        var needsYou = 0
        var done = 0
        store.onNeedsYou = { _ in needsYou += 1 }
        store.onDone = { _ in done += 1 }

        store.apply(event(.sessionStart), now: t0)
        store.apply(event(.notificationIdle), now: at(1))
        store.apply(event(.toolStarted), now: at(2))
        store.apply(event(.toolFinished), now: at(3))
        XCTAssertEqual(needsYou, 0)
        XCTAssertEqual(done, 0)
    }

    // MARK: - Identity and projects

    func testASessionCarriesItsProjectAndHost() {
        let store = makeStore()
        store.apply(
            event(.sessionStart, cwd: "/Users/tester/Projects/alpha", pid: 4242),
            now: t0
        )
        let session = store.sessions.first
        XCTAssertEqual(session?.id, "claude:s1")
        XCTAssertEqual(session?.sessionID, "s1")
        XCTAssertEqual(session?.projectName, "Projects / alpha")
        XCTAssertEqual(session?.cwd, "/Users/tester/Projects/alpha")
        XCTAssertEqual(session?.host.pid, 4242)
        XCTAssertEqual(session?.startedAt, t0)
        XCTAssertFalse(session?.isApproximate ?? true)
    }

    func testTheSameSessionIDFromTwoSourcesIsTwoSessions() {
        let store = makeStore()
        store.apply(event(.promptSubmitted, source: .claude, sessionID: "x"), now: t0)
        store.apply(event(.codexTurnComplete, source: .codex, sessionID: "x"), now: at(1))
        XCTAssertEqual(Set(store.sessions.map(\.id)), ["claude:x", "codex:x"])
        XCTAssertEqual(store.sessions(for: .claude).map(\.id), ["claude:x"])
        XCTAssertEqual(store.sessions(for: .codex).map(\.id), ["codex:x"])
    }

    func testASessionWithoutACwdStillHasAName() {
        let store = makeStore()
        store.apply(event(.sessionStart, cwd: nil), now: t0)
        XCTAssertEqual(store.sessions.first?.projectName, "Unknown project")
    }

    // MARK: - Sorting

    func testSessionsSortByStateThenRecency() {
        let store = makeStore()
        store.apply(event(.sessionStart, sessionID: "idle"), now: t0)
        store.apply(event(.stop, sessionID: "done"), now: at(1))
        store.apply(event(.promptSubmitted, sessionID: "workingOld"), now: at(2))
        store.apply(event(.promptSubmitted, sessionID: "workingNew"), now: at(3))
        store.apply(event(.permissionRequested, sessionID: "needsYou"), now: at(4))

        XCTAssertEqual(
            store.sessions.map(\.sessionID),
            ["needsYou", "workingNew", "workingOld", "done", "idle"]
        )
    }

    // MARK: - History

    func testSessionEndWritesOneHistoryRecord() throws {
        let store = makeStore()
        store.apply(event(.sessionStart), now: t0)
        store.apply(event(.promptSubmitted), now: at(10))
        store.apply(event(.permissionRequested), now: at(20))
        store.apply(event(.promptSubmitted), now: at(30))
        store.apply(event(.sessionEnd), now: at(40))

        let records = try AgentHistoryStore(fileURL: historyURL).load()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.id, "claude:s1")
        XCTAssertEqual(records.first?.source, .claude)
        XCTAssertEqual(records.first?.project, "Projects / alpha")
        XCTAssertEqual(records.first?.startedAt, t0)
        XCTAssertEqual(records.first?.endedAt, at(40))
        XCTAssertEqual(records.first?.turns, 2)
        XCTAssertEqual(records.first?.needsYouCount, 1)
    }

    // MARK: - Pending permission (phase 4)

    func testSetPendingPermissionPatchesTheRowAndPublishes() {
        let store = makeStore()
        store.apply(event(.permissionRequested), now: t0)
        var emissions = 0
        let cancellable = store.$sessions.dropFirst().sink { _ in emissions += 1 }
        defer { cancellable.cancel() }

        store.setPendingPermission(id: AgentFixture.requestID, for: "claude:s1")
        XCTAssertEqual(store.sessions.first?.pendingPermissionID, AgentFixture.requestID)
        XCTAssertEqual(emissions, 1)

        store.setPendingPermission(id: AgentFixture.requestID, for: "claude:s1")
        XCTAssertEqual(emissions, 1, "same value, no redraw")

        store.setPendingPermission(id: nil, for: "claude:s1")
        XCTAssertNil(store.sessions.first?.pendingPermissionID)
        XCTAssertEqual(emissions, 2)
    }

    func testPendingPermissionSetBeforeTheSessionExistsLandsOnTheRow() {
        // Bootstrap registers with the broker before applying the event, so the very
        // first thing the store hears about a session can be its pending id.
        let store = makeStore()
        store.setPendingPermission(id: AgentFixture.requestID, for: "claude:s1")
        XCTAssertTrue(store.sessions.isEmpty, "remembering an id does not invent a row")

        store.apply(event(.permissionRequested), now: t0)
        XCTAssertEqual(store.sessions.first?.state, .needsYou)
        XCTAssertEqual(store.sessions.first?.pendingPermissionID, AgentFixture.requestID)
    }

    func testPendingPermissionSurvivesEveryEventUntilTheBrokerClearsIt() {
        // Claude Code runs pre-approved tool calls alongside the one that is waiting,
        // so tool events land *during* a hold. The row's buttons must stay until the
        // broker — the only authority on the hold — clears the id, whatever the
        // state did in between.
        let during: [(AgentEvent.Kind, String)] = [
            (.toolStarted, "tool started"), (.toolFinished, "tool finished"), (.promptSubmitted, "prompt"),
            (.stop, "stop"), (.notificationIdle, "idle"), (.sessionStart, "session start"),
        ]
        for (kind, label) in during {
            let store = makeStore()
            store.apply(event(.permissionRequested), now: t0)
            store.setPendingPermission(id: AgentFixture.requestID, for: "claude:s1")
            store.apply(event(kind), now: at(1))
            XCTAssertEqual(store.sessions.first?.pendingPermissionID, AgentFixture.requestID, label)

            store.setPendingPermission(id: nil, for: "claude:s1")
            XCTAssertNil(store.sessions.first?.pendingPermissionID, label)
            // And it stays cleared: a later apply must not resurrect it from the map.
            store.apply(event(.permissionRequested), now: at(2))
            XCTAssertNil(store.sessions.first?.pendingPermissionID, "\(label): stale id came back")
        }
    }

    func testPendingPermissionSurvivesEventsThatStayInNeedsYou() {
        let store = makeStore()
        store.apply(event(.permissionRequested), now: t0)
        store.setPendingPermission(id: AgentFixture.requestID, for: "claude:s1")
        store.apply(event(.notificationPermission), now: at(1))
        XCTAssertEqual(store.sessions.first?.pendingPermissionID, AgentFixture.requestID)
        store.apply(event(.unknown("PreCompact")), now: at(2))
        XCTAssertEqual(store.sessions.first?.pendingPermissionID, AgentFixture.requestID)
    }

    func testSessionEndForgetsThePendingPermission() {
        let store = makeStore()
        store.apply(event(.permissionRequested), now: t0)
        store.setPendingPermission(id: AgentFixture.requestID, for: "claude:s1")
        store.apply(event(.sessionEnd), now: at(1))
        store.apply(event(.permissionRequested), now: at(2))
        XCTAssertNil(store.sessions.first?.pendingPermissionID)
    }

    func testAHeldPermissionKeepsTheTextTheButtonsAreAbout() {
        // Claude Code runs pre-approved calls during a hold, and a parallel subagent
        // shares the session id. The banner and the two buttons are about *this*
        // request, so the row must keep saying what it is holding.
        let store = makeStore()
        store.apply(event(.permissionRequested, toolName: "Edit", toolSummary: "Edit WalletView.swift",
                          toolDetail: "/Users/me/WalletView.swift"), now: t0)
        store.setPendingPermission(id: AgentFixture.requestID, for: "claude:s1")

        store.apply(event(.toolStarted, toolName: "Read", toolSummary: "Read A.swift",
                          toolDetail: "/tmp/A.swift"), now: at(5))
        store.apply(event(.toolFinished, toolName: "Bash", toolSummary: "swift test",
                          toolDetail: "swift test"), now: at(6))

        let session = store.sessions.first
        XCTAssertEqual(session?.activity, "Edit WalletView.swift")
        XCTAssertEqual(session?.activityDetail, "/Users/me/WalletView.swift")
        XCTAssertEqual(session?.state, .needsYou, "a tool call is not an answer to the request")
        XCTAssertEqual(session?.stateSince, t0)
    }

    func testAHeldPermissionKeepsItsAttentionToo() {
        let store = makeStore()
        store.apply(event(.toolStarted, toolName: "AskUserQuestion", toolSummary: "Question: Tabs or spaces?",
                          toolDetail: "Tabs or spaces?", attention: .question(count: 1, multiSelect: false)), now: t0)
        store.setPendingPermission(id: AgentFixture.requestID, for: "claude:s1")

        // The PostToolUse that ends a question is the answer to *that* tool call;
        // while a request is held it belongs to whatever else is running.
        store.apply(event(.toolFinished, toolName: "AskUserQuestion", toolSummary: "Question: Tabs or spaces?",
                          toolDetail: "Tabs or spaces?"), now: at(5))

        XCTAssertEqual(store.sessions.first?.attention, .question(count: 1, multiSelect: false))
        XCTAssertEqual(store.sessions.first?.state, .needsYou)
    }

    func testTheRowMovesAgainOnceTheBrokerReleasesTheHold() {
        let store = makeStore()
        store.apply(event(.permissionRequested, toolName: "Edit", toolSummary: "Edit WalletView.swift",
                          toolDetail: "/Users/me/WalletView.swift"), now: t0)
        store.setPendingPermission(id: AgentFixture.requestID, for: "claude:s1")
        store.setPendingPermission(id: nil, for: "claude:s1")

        store.apply(event(.toolStarted, toolName: "Read", toolSummary: "Read A.swift",
                          toolDetail: "/tmp/A.swift"), now: at(7))

        XCTAssertEqual(store.sessions.first?.activity, "Read A.swift", "the hold was a hold, not a freeze")
        XCTAssertEqual(store.sessions.first?.state, .working)
    }

    func testSetPendingPermissionForAnUnknownSessionIsHarmless() {
        let store = makeStore()
        store.setPendingPermission(id: nil, for: "claude:never")
        store.setPendingPermission(id: "x", for: "claude:never")
        store.setPendingPermission(id: nil, for: "claude:never")
        XCTAssertTrue(store.sessions.isEmpty)
    }

    // MARK: - Passive fixtures

    private func passive(
        source: AgentSource = .claude,
        sessionID: String = "s1",
        project: String = "Projects / alpha",
        cwd: String? = "/Users/tester/Projects/alpha",
        state: AgentState = .idle,
        at seen: Date? = nil
    ) -> AgentSession {
        let seenAt = seen ?? t0
        return AgentSession(
            sessionID: sessionID,
            source: source,
            projectName: project,
            cwd: cwd,
            state: state,
            activity: nil,
            stateSince: seenAt,
            lastEventAt: seenAt,
            startedAt: seenAt,
            host: AgentHostInfo(pid: nil, bundleID: nil, tty: nil),
            isApproximate: true,
            turns: 0,
            needsYouCount: 0
        )
    }

    // MARK: - mergePassive

    func testAPassiveSessionAppears() {
        let store = makeStore()
        store.mergePassive([passive(state: .working, at: t0)], now: t0)

        let session = store.sessions.first
        XCTAssertEqual(session?.id, "claude:s1")
        XCTAssertEqual(session?.state, .working)
        XCTAssertEqual(session?.projectName, "Projects / alpha")
        XCTAssertTrue(session?.isApproximate ?? false)
    }

    func testAPassiveSessionMirrorsTheScanAndDisappearsWithIt() {
        let store = makeStore()
        store.mergePassive([passive(state: .working, at: t0)], now: t0)
        store.mergePassive([passive(state: .idle, at: at(60))], now: at(60))
        XCTAssertEqual(store.sessions.first?.state, .idle)
        XCTAssertEqual(store.sessions.first?.stateSince, at(60))
        XCTAssertEqual(store.sessions.first?.startedAt, t0, "we keep the earliest sighting")

        store.mergePassive([], now: at(120))
        XCTAssertTrue(store.sessions.isEmpty, "the log aged out of the scan window")
    }

    func testAHookTrackedClaudeSessionIgnoresThePassiveReading() {
        let store = makeStore()
        store.apply(event(.stop), now: t0)
        store.mergePassive([passive(state: .working, at: at(60))], now: at(60))

        let session = store.sessions.first
        XCTAssertEqual(session?.state, .done, "the hook knows the turn finished; the file mtime does not")
        XCTAssertEqual(session?.stateSince, t0)
        XCTAssertEqual(session?.lastEventAt, t0)
        XCTAssertFalse(session?.isApproximate ?? true)
    }

    func testAHookTrackedSessionSurvivesDisappearingFromTheScan() {
        let store = makeStore()
        store.apply(event(.promptSubmitted), now: t0)
        store.mergePassive([], now: at(60))
        XCTAssertEqual(store.sessions.map(\.id), ["claude:s1"])
    }

    func testAPassiveWorkingUpgradesACodexSessionOnly() {
        // Codex has no "turn started" event — a rollout file that just changed is the
        // only evidence the agent is running again.
        let store = makeStore()
        store.apply(event(.codexTurnComplete, source: .codex, sessionID: "t1"), now: t0)
        store.mergePassive(
            [passive(source: .codex, sessionID: "t1", project: "Projects / beta",
                     cwd: "/Users/tester/Projects/beta", state: .working, at: at(60))],
            now: at(60)
        )

        let session = store.sessions.first
        XCTAssertEqual(session?.state, .working)
        XCTAssertEqual(session?.stateSince, at(60))
        XCTAssertFalse(session?.isApproximate ?? true, "it is still a hook-tracked session")
    }

    /// Codex writes a turn's last lines a moment before it fires Stop, and the scan
    /// calls a rollout working for 30 seconds after its last write. A poll in that half
    /// minute used to lift the finished row back to working, where it stayed. A write
    /// from before the Stop is the turn that ended, not a new one.
    func testARolloutWriteFromBeforeTheStopDoesNotLiftAFinishedCodexSession() {
        let store = makeStore()
        store.apply(event(.codexTurnComplete, source: .codex, sessionID: "t1"), now: t0)
        store.mergePassive(
            [passive(source: .codex, sessionID: "t1", state: .working, at: at(-1))],
            now: at(20)
        )

        let session = store.sessions.first
        XCTAssertEqual(session?.state, .done)
        XCTAssertEqual(session?.stateSince, t0)
    }

    /// The margin is five seconds, and a write exactly at the margin is still the turn
    /// that ended.
    func testOnlyAWriteMoreThanFiveSecondsAfterTheStopLiftsTheSession() {
        let store = makeStore()
        store.apply(event(.codexTurnComplete, source: .codex, sessionID: "t1"), now: t0)

        store.mergePassive([passive(source: .codex, sessionID: "t1", state: .working, at: at(5))], now: at(20))
        XCTAssertEqual(store.sessions.first?.state, .done)

        store.mergePassive([passive(source: .codex, sessionID: "t1", state: .working, at: at(6))], now: at(21))
        XCTAssertEqual(store.sessions.first?.state, .working)
        XCTAssertEqual(store.sessions.first?.stateSince, at(21))
    }

    func testTheSameMarginAppliesToACodexSessionThatJustStarted() {
        let store = makeStore()
        store.apply(event(.sessionStart, source: .codex, sessionID: "t1"), now: t0)
        store.mergePassive([passive(source: .codex, sessionID: "t1", state: .working, at: at(2))], now: at(10))
        XCTAssertEqual(store.sessions.first?.state, .idle, "a write from the moment the session started is not a turn")
    }

    /// Only a working the scan itself guessed can be taken back by it. A state a hook
    /// set — done after the turn ended, working after a prompt — is the hook's, and a
    /// quiet file says nothing against it.
    func testAPassiveIdleNeverOverrulesAStateAHookSet() {
        let store = makeStore()
        store.apply(event(.codexTurnComplete, source: .codex, sessionID: "t1"), now: t0)
        store.apply(event(.promptSubmitted, source: .codex, sessionID: "t2"), now: t0)
        store.mergePassive(
            [
                passive(source: .codex, sessionID: "t1", state: .idle, at: at(60)),
                passive(source: .codex, sessionID: "t2", state: .idle, at: at(60)),
            ],
            now: at(90)
        )
        XCTAssertEqual(store.sessions.first(where: { $0.sessionID == "t1" })?.state, .done)
        XCTAssertEqual(store.sessions.first(where: { $0.sessionID == "t2" })?.state, .working)
    }

    /// A working the scan lifted is a guess. Once the rollout has gone quiet the scan
    /// takes it back: the row returns to exactly the state the lift replaced, since
    /// the file's last write. Before 2.7.0 every later idle reading was ignored and
    /// the row said "working" until the next hook event.
    func testALaterPassiveIdleRestoresTheStateTheScanReplaced() {
        let store = makeStore()
        store.apply(event(.codexTurnComplete, source: .codex, sessionID: "t1"), now: t0)
        store.mergePassive([passive(source: .codex, sessionID: "t1", state: .working, at: at(10))], now: at(20))
        XCTAssertEqual(store.sessions.first?.state, .working)

        store.mergePassive([passive(source: .codex, sessionID: "t1", state: .idle, at: at(10))], now: at(90))

        let session = store.sessions.first
        XCTAssertEqual(session?.state, .done, "a done row lifted and undone reads done again")
        XCTAssertEqual(session?.stateSince, at(10), "since the file's last write")
        XCTAssertFalse(session?.isApproximate ?? true, "still the hook's row")
    }

    func testAnIdleRowLiftedAndUndoneIsIdleAgain() {
        let store = makeStore()
        store.apply(event(.sessionStart, source: .codex, sessionID: "t1"), now: t0)
        store.mergePassive([passive(source: .codex, sessionID: "t1", state: .working, at: at(10))], now: at(20))
        XCTAssertEqual(store.sessions.first?.state, .working)

        store.mergePassive([passive(source: .codex, sessionID: "t1", state: .idle, at: at(10))], now: at(90))

        XCTAssertEqual(store.sessions.first?.state, .idle)
        XCTAssertEqual(store.sessions.first?.stateSince, at(10))
    }

    /// Gone from the 30-minute window is quieter than idle; with no write time left to
    /// read, the restored state counts from now.
    func testALiftedSessionThatLeavesTheScanWindowGetsItsStateBackToo() {
        let store = makeStore()
        store.apply(event(.codexTurnComplete, source: .codex, sessionID: "t1"), now: t0)
        store.mergePassive([passive(source: .codex, sessionID: "t1", state: .working, at: at(10))], now: at(20))

        store.mergePassive([], now: at(3600))

        XCTAssertEqual(store.sessions.map(\.id), ["codex:t1"], "a hook-tracked row is not dropped with the scan")
        XCTAssertEqual(store.sessions.first?.state, .done)
        XCTAssertEqual(store.sessions.first?.stateSince, at(3600))
    }

    /// Any hook event makes a lifted row the hook's again, and a quiet file has no say
    /// over what a hook reported.
    func testAHookEventMakesALiftedRowTheHooksAgain() {
        let store = makeStore()
        store.apply(event(.codexTurnComplete, source: .codex, sessionID: "t1"), now: t0)
        store.mergePassive([passive(source: .codex, sessionID: "t1", state: .working, at: at(10))], now: at(20))

        store.apply(event(.toolStarted, source: .codex, sessionID: "t1", toolSummary: "Bash: swift test"), now: at(30))
        store.mergePassive([passive(source: .codex, sessionID: "t1", state: .idle, at: at(30))], now: at(90))

        XCTAssertEqual(store.sessions.first?.state, .working)
        XCTAssertEqual(store.sessions.first?.activity, "Bash: swift test")
    }

    /// What the store remembers about a lift, and that a hook event forgets both.
    func testTheLiftRemembersWhatItReplacedUntilAHookSpeaks() {
        let store = makeStore()
        store.apply(event(.codexTurnComplete, source: .codex, sessionID: "t1"), now: t0)
        store.mergePassive([passive(source: .codex, sessionID: "t1", state: .working, at: at(10))], now: at(20))
        XCTAssertEqual(store.sessions.first?.workingFromScan, true)
        XCTAssertEqual(store.sessions.first?.stateBeforeScan, .done)

        store.apply(event(.unknown("PreCompact"), source: .codex, sessionID: "t1"), now: at(30))

        XCTAssertEqual(store.sessions.first?.workingFromScan, false)
        XCTAssertNil(store.sessions.first?.stateBeforeScan)
        XCTAssertEqual(store.sessions.first?.state, .working, "an event we do not model changes no state")
    }

    func testAPassiveWorkingNeverTouchesAClaudeNeedsYou() {
        let store = makeStore()
        store.apply(event(.permissionRequested), now: t0)
        store.mergePassive([passive(state: .working, at: at(60))], now: at(60))
        XCTAssertEqual(store.sessions.first?.state, .needsYou)
    }

    func testAHookEventTakesOverAPassiveSession() {
        let store = makeStore()
        store.mergePassive([passive(state: .working, at: t0)], now: t0)
        store.apply(event(.permissionRequested, toolSummary: "Bash: rm -rf build"), now: at(30))

        let session = store.sessions.first
        XCTAssertEqual(store.sessions.count, 1, "same id, same row")
        XCTAssertEqual(session?.state, .needsYou)
        XCTAssertEqual(session?.activity, "Bash: rm -rf build")
        XCTAssertFalse(session?.isApproximate ?? true)

        // And the scan no longer has any say over it.
        store.mergePassive([passive(state: .idle, at: at(60))], now: at(60))
        XCTAssertEqual(store.sessions.first?.state, .needsYou)
    }

    func testMergeKeepsTheListSorted() {
        let store = makeStore()
        store.apply(event(.permissionRequested, sessionID: "needsYou"), now: t0)
        store.mergePassive([
            passive(sessionID: "idle", state: .idle, at: at(10)),
            passive(sessionID: "working", state: .working, at: at(5)),
        ], now: at(10))

        XCTAssertEqual(store.sessions.map(\.sessionID), ["needsYou", "working", "idle"])
    }

    func testAPassiveScanDoesNotResurrectAnEndedSession() {
        let store = makeStore()
        store.apply(event(.promptSubmitted), now: t0)
        store.apply(event(.sessionEnd), now: at(1))
        store.mergePassive([passive(state: .idle, at: at(2))], now: at(2))
        XCTAssertTrue(store.sessions.isEmpty, "the transcript is still on disk, but the hook said the session ended")

        let later = at(AgentSessionStore.endedTombstoneTTL + 3)
        store.mergePassive([passive(state: .idle, at: later)], now: later)
        XCTAssertEqual(store.sessions.count, 1, "once the tombstone expires the file counts as a session again")
    }

    func testAHookEventAfterSessionEndClearsTheTombstone() {
        let store = makeStore()
        store.apply(event(.sessionEnd), now: t0)
        store.apply(event(.promptSubmitted), now: at(1))
        XCTAssertEqual(store.sessions.count, 1)
        store.mergePassive([passive(state: .idle, at: at(2))], now: at(2))
        XCTAssertEqual(store.sessions.first?.state, .working, "a live hook session is never overruled by the scan")
    }

    // MARK: - Seen from its beginning (spec 2026-12-23 backlog closure § P1, A6)

    func testAStartupOrAClearMarksANewRowAsSeenFromItsBeginning() {
        for source in [AgentSource.claude, .codex] {
            for began in ["startup", "clear"] {
                let store = makeStore()
                store.apply(event(.sessionStart, source: source, startSource: began), now: t0)
                XCTAssertEqual(store.sessions.first?.startWasSeen, true, "\(source) \(began)")
            }
        }
    }

    func testAStartThatEarlierTurnsMayPrecedeLeavesTheRowUnmarked() {
        for source in [AgentSource.claude, .codex] {
            for began in ["resume", "compact", "fork", "Startup", "something-new", ""] {
                let store = makeStore()
                store.apply(event(.sessionStart, source: source, startSource: began), now: t0)
                XCTAssertEqual(store.sessions.first?.startWasSeen, false, "\(source) \"\(began)\"")
            }
        }
    }

    /// Hooks are async: the prompt of `claude "fix it"` can arrive before its own start.
    func testAStartOvertakenByItsOwnPromptStillMarksTheRow() throws {
        let overtakers: [AgentEvent.Kind] = [.promptSubmitted, .toolStarted, .permissionRequested, .notificationIdle]
        for source in [AgentSource.claude, .codex] {
            for began in ["startup", "clear"] {
                for kind in overtakers {
                    let store = makeStore()
                    store.apply(event(kind, source: source), now: t0)
                    XCTAssertEqual(store.sessions.first?.startWasSeen, false, "\(kind): nobody has said how it began")
                    store.apply(event(.sessionStart, source: source, startSource: began), now: at(1))
                    XCTAssertEqual(store.sessions.first?.startWasSeen, true, "\(source) \(kind), then \(began)")
                }
            }
        }

        let store = makeStore()
        store.apply(event(.promptSubmitted), now: t0)
        store.apply(event(.sessionStart, startSource: "startup"), now: at(1))
        store.apply(event(.toolStarted, toolSummary: "Edit A.swift"), now: at(2))
        store.apply(event(.stop), now: at(3))
        XCTAssertEqual(
            AgentNotificationRules.doneBody(for: try XCTUnwrap(store.sessions.first)), "Edit A.swift · 1 turn"
        )
    }

    func testAnOvertakenStartThatEarlierTurnsMayPrecedeLeavesTheRowUnmarked() {
        for began in ["resume", "compact", "fork", "something-new"] {
            let store = makeStore()
            store.apply(event(.promptSubmitted), now: t0)
            store.apply(event(.sessionStart, startSource: began), now: at(1))
            XCTAssertEqual(store.sessions.first?.startWasSeen, false, began)
        }
    }

    /// The app started while the agent worked, and the turn it met halfway has finished. A start
    /// after that cannot vouch for the turns before it, however many prompts follow.
    func testAStartAfterAFinishedTurnDoesNotMarkTheRow() {
        for finished in [AgentEvent.Kind.stop, .codexTurnComplete] {
            for began in ["startup", "clear"] {
                let store = makeStore()
                store.apply(event(.toolStarted), now: t0)
                store.apply(event(finished), now: at(1))
                store.apply(event(.sessionStart, startSource: began), now: at(2))
                XCTAssertEqual(store.sessions.first?.startWasSeen, false, "\(finished), then \(began)")
                store.apply(event(.promptSubmitted), now: at(3))
                store.apply(event(.sessionStart, startSource: began), now: at(4))
                XCTAssertEqual(store.sessions.first?.startWasSeen, false, "\(finished), a prompt, then \(began)")
            }
        }
    }

    /// A CLI whose start does not say how the session began behaves as it did before the word was
    /// read: the turns are counted from there, whatever came before.
    func testAStartThatDoesNotSayHowItBeganKeepsTheCount() {
        for source in [AgentSource.claude, .codex] {
            let prompt = event(.promptSubmitted, source: source)
            let histories: [[AgentEvent]] = [[], [prompt], [prompt, event(.stop, source: source)]]
            for history in histories {
                let store = makeStore()
                for earlier in history { store.apply(earlier, now: t0) }
                store.apply(event(.sessionStart, source: source), now: at(1))
                XCTAssertEqual(store.sessions.first?.startWasSeen, true, "\(source) after \(history.count) events")
            }
        }
    }

    func testAStartTakingOverAGuessedRowMarksItOnlyWhenItBeginsTheSession() {
        for (began, expected) in [("startup", true), ("clear", true), ("compact", false), ("resume", false)] {
            let store = makeStore()
            store.mergePassive([passive(state: .working, at: t0)], now: t0)
            XCTAssertEqual(store.sessions.first?.startWasSeen, false, "a guess never is")
            store.apply(event(.sessionStart, startSource: began), now: at(1))
            XCTAssertEqual(store.sessions.count, 1)
            XCTAssertEqual(store.sessions.first?.isApproximate, false)
            XCTAssertEqual(store.sessions.first?.startWasSeen, expected, began)
        }
    }

    func testALaterCompactResumeOrScanKeepsTheMark() {
        let store = makeStore()
        store.apply(event(.sessionStart, startSource: "startup"), now: t0)
        store.apply(event(.promptSubmitted), now: at(1))
        store.apply(event(.sessionStart, startSource: "compact"), now: at(2))
        store.apply(event(.sessionStart, startSource: "resume"), now: at(3))
        store.mergePassive([passive(state: .working, at: at(60))], now: at(60))

        XCTAssertEqual(store.sessions.first?.startWasSeen, true)
        XCTAssertEqual(store.sessions.first?.turns, 1)
    }

    /// The report this fixes: after a relaunch a long session's banner said "1 turn".
    func testTheFinishedBannerCountsTurnsOnlyForASessionSeenFromItsBeginning() throws {
        let turn = [event(.promptSubmitted), event(.toolStarted, toolSummary: "Edit A.swift"), event(.stop)]
        let relaunched = makeStore()
        for one in turn { relaunched.apply(one, now: at(1)) }
        XCTAssertEqual(
            AgentNotificationRules.doneBody(for: try XCTUnwrap(relaunched.sessions.first)), "Edit A.swift"
        )

        let whole = makeStore()
        whole.apply(event(.sessionStart, startSource: "startup"), now: t0)
        for one in turn { whole.apply(one, now: at(1)) }
        XCTAssertEqual(
            AgentNotificationRules.doneBody(for: try XCTUnwrap(whole.sessions.first)), "Edit A.swift · 1 turn"
        )
    }

    // MARK: - A start that comes while the agent works (spec 2026-12-23 backlog closure § P1)

    /// A prompt can overtake its own start, and a compaction sends a start in the middle of a turn.
    func testASessionStartDoesNotTakeAWorkingSessionBackToIdle() {
        let words: [String?] = ["startup", "clear", "compact", "resume", "fork", nil]
        for source in [AgentSource.claude, .codex] {
            for began in words {
                let store = makeStore()
                store.apply(event(.promptSubmitted, source: source), now: t0)
                store.apply(event(.sessionStart, source: source, startSource: began), now: at(1))
                let label = "\(source) \(began ?? "no word")"
                XCTAssertEqual(store.sessions.first?.state, .working, label)
                XCTAssertEqual(store.sessions.first?.stateSince, t0, "one stretch of working, \(label)")
            }
        }
    }

    /// A working the scan guessed is no hook's word, and once a hook has spoken no scan takes it
    /// back: there the start decides, as it does for a session that has finished.
    func testASessionStartStillIdlesARowNoHookCalledWorking() {
        let guessed = makeStore()
        guessed.mergePassive([passive(state: .working, at: t0)], now: t0)
        guessed.apply(event(.sessionStart, startSource: "resume"), now: at(1))
        XCTAssertEqual(guessed.sessions.first?.state, .idle, "a row read from the log")

        let lifted = makeStore()
        lifted.apply(event(.codexTurnComplete, source: .codex), now: t0)
        lifted.mergePassive([passive(source: .codex, state: .working, at: at(10))], now: at(20))
        XCTAssertEqual(lifted.sessions.first?.workingFromScan, true)
        lifted.apply(event(.sessionStart, source: .codex, startSource: "resume"), now: at(30))
        XCTAssertEqual(lifted.sessions.first?.state, .idle, "a Codex row the scan lifted")

        let finished = makeStore()
        finished.apply(event(.stop), now: t0)
        finished.apply(event(.sessionStart, startSource: "compact"), now: at(1))
        XCTAssertEqual(finished.sessions.first?.state, .idle, "a finished one")
    }

    // MARK: - pruneStale

    func testAStaleSessionWithADeadHostIsDropped() throws {
        let store = makeStore()
        // Far above the kernel's pid ceiling, so it can never name a live process.
        store.apply(event(.sessionStart, pid: Int32.max), now: t0)
        store.apply(event(.promptSubmitted), now: t0)
        store.pruneStale(now: t0.addingTimeInterval(AgentSessionStore.staleAfter + 1))

        XCTAssertTrue(store.sessions.isEmpty)
        let records = try AgentHistoryStore(fileURL: historyURL).load()
        XCTAssertEqual(records.map(\.id), ["claude:s1"], "a pruned session is still a session that ran")
        XCTAssertEqual(records.first?.turns, 1)
    }

    func testAStaleSessionWhoseHostIsStillRunningIsKept() {
        let store = makeStore()
        store.apply(event(.sessionStart, pid: getpid()), now: t0)
        store.pruneStale(now: t0.addingTimeInterval(AgentSessionStore.staleAfter + 1))
        XCTAssertEqual(store.sessions.count, 1, "the terminal is still open — the session may just be quiet")
    }

    func testASessionWithoutAHostPIDIsDroppedOnceStale() {
        let store = makeStore()
        store.apply(event(.sessionStart, pid: nil), now: t0)
        store.pruneStale(now: t0.addingTimeInterval(AgentSessionStore.staleAfter + 1))
        XCTAssertTrue(store.sessions.isEmpty)
    }

    func testAFreshSessionIsNeverPruned() {
        let store = makeStore()
        store.apply(event(.sessionStart, pid: Int32.max), now: t0)
        store.pruneStale(now: t0.addingTimeInterval(AgentSessionStore.staleAfter - 1))
        XCTAssertEqual(store.sessions.count, 1)
    }

    func testAPrunedPassiveSessionWritesNoHistory() throws {
        // Its turns are 0 and its startedAt is only when we first saw the file: a
        // record would be fiction.
        let store = makeStore()
        store.mergePassive([passive(state: .idle, at: t0)], now: t0)
        store.pruneStale(now: t0.addingTimeInterval(AgentSessionStore.staleAfter + 1))

        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertEqual(try AgentHistoryStore(fileURL: historyURL).load(), [])
    }

    /// The scan runs every few seconds and normally finds exactly what it found last
    /// time; republishing the same array would redraw every observer for nothing.
    func testRepeatingTheSameScanPublishesOnce() {
        let store = makeStore()
        var emissions = 0
        let cancellable = store.$sessions.sink { _ in emissions += 1 }
        defer { cancellable.cancel() }
        XCTAssertEqual(emissions, 1, "@Published emits the current value on subscription")

        store.mergePassive([passive(state: .working, at: t0)], now: t0)
        store.mergePassive([passive(state: .working, at: t0)], now: at(5))

        XCTAssertEqual(emissions, 2)
        XCTAssertEqual(store.sessions.count, 1)
    }

    // MARK: - Attention (questions and plans)

    func testAQuestionPutsTheSessionInNeedsYouWithItsText() {
        let store = makeStore()
        store.apply(event(.promptSubmitted), now: t0)

        store.apply(event(
            .toolStarted, toolName: "AskUserQuestion",
            toolSummary: "Question: Tabs or spaces?", toolDetail: "Tabs or spaces?\n• Tabs\n• Spaces",
            attention: .question(count: 1, multiSelect: false)
        ), now: at(5))

        let session = store.sessions.first
        XCTAssertEqual(session?.state, .needsYou)
        XCTAssertEqual(session?.attention, .question(count: 1, multiSelect: false))
        XCTAssertEqual(session?.activity, "Question: Tabs or spaces?")
        XCTAssertEqual(session?.activityDetail, "Tabs or spaces?\n• Tabs\n• Spaces")
        XCTAssertEqual(session?.needsYouCount, 1, "a question is counted like an approval")
        XCTAssertEqual(session?.stateSince, at(5))
    }

    func testAPlanPutsTheSessionInNeedsYou() {
        let store = makeStore()
        store.apply(event(
            .toolStarted, toolName: "ExitPlanMode",
            toolSummary: "Plan ready for review: Rework the ring", toolDetail: "# Rework the ring",
            attention: .plan
        ), now: t0)
        XCTAssertEqual(store.sessions.first?.state, .needsYou)
        XCTAssertEqual(store.sessions.first?.attention, .plan)
    }

    func testAnsweringTheQuestionClearsTheAttention() {
        let store = makeStore()
        store.apply(event(.toolStarted, toolName: "AskUserQuestion", toolSummary: "Question: Tabs or spaces?",
                          toolDetail: "Tabs or spaces?", attention: .question(count: 1, multiSelect: false)), now: t0)

        store.apply(event(.toolFinished, toolName: "AskUserQuestion", toolSummary: "Question: Tabs or spaces?",
                          toolDetail: "Tabs or spaces?", attention: .question(count: 1, multiSelect: false)), now: at(30))

        let session = store.sessions.first
        XCTAssertNil(session?.attention)
        XCTAssertNil(session?.activity, "the question is answered; the row goes back to plain Working")
        XCTAssertNil(session?.activityDetail)
        XCTAssertEqual(session?.state, .working)
    }

    func testAToolEventForSomethingElseLeavesTheQuestionOnScreen() {
        let store = makeStore()
        store.apply(event(.toolStarted, toolName: "AskUserQuestion", toolSummary: "Question: Tabs or spaces?",
                          toolDetail: "Tabs or spaces?", attention: .question(count: 1, multiSelect: false)), now: t0)

        store.apply(event(.toolFinished, toolName: "Bash", toolSummary: "swift test"), now: at(5))
        store.apply(event(.toolStarted, toolName: "Read", toolSummary: "Read A.swift", toolDetail: "/tmp/A.swift"), now: at(6))

        let session = store.sessions.first
        XCTAssertEqual(session?.attention, .question(count: 1, multiSelect: false))
        XCTAssertEqual(session?.activity, "Question: Tabs or spaces?")
        XCTAssertEqual(session?.activityDetail, "Tabs or spaces?")
        XCTAssertEqual(session?.state, .needsYou)
    }

    func testTheIdlePromptDoesNotDismissAQuestion() {
        // Claude Code fires `Notification` "waiting for your input" 60 seconds into a
        // question. It is the same wait, not the end of it: dropping to Idle would
        // withdraw the banner and take the row out of Needs you while the terminal
        // is still holding the prompt open.
        let store = makeStore()
        store.apply(event(.toolStarted, toolName: "AskUserQuestion", toolSummary: "Question: Tabs or spaces?",
                          toolDetail: "Tabs or spaces?", attention: .question(count: 1, multiSelect: false)), now: t0)

        store.apply(event(.notificationIdle), now: at(60))

        let session = store.sessions.first
        XCTAssertEqual(session?.state, .needsYou)
        XCTAssertEqual(session?.attention, .question(count: 1, multiSelect: false))
        XCTAssertEqual(session?.activity, "Question: Tabs or spaces?")
        XCTAssertEqual(session?.stateSince, t0, "the wait did not restart")
        XCTAssertEqual(session?.needsYouCount, 1, "one episode, counted once")
    }

    func testTheIdlePromptStillGoesIdleWithNoQuestionOpen() {
        let store = makeStore()
        store.apply(event(.toolStarted, toolName: "Bash", toolSummary: "swift test"), now: t0)
        store.apply(event(.notificationIdle), now: at(60))
        XCTAssertEqual(store.sessions.first?.state, .idle)
    }

    func testANewPromptClearsTheAttention() {
        let store = makeStore()
        store.apply(event(.toolStarted, toolName: "ExitPlanMode", toolSummary: "Plan ready for review: X",
                          toolDetail: "# X", attention: .plan), now: t0)

        store.apply(event(.promptSubmitted), now: at(10))

        XCTAssertNil(store.sessions.first?.attention)
        XCTAssertNil(store.sessions.first?.activityDetail)
        XCTAssertEqual(store.sessions.first?.state, .working)
    }

    func testStopClearsTheAttention() {
        let store = makeStore()
        store.apply(event(.toolStarted, toolName: "ExitPlanMode", toolSummary: "Plan ready for review: X",
                          toolDetail: "# X", attention: .plan), now: t0)

        store.apply(event(.stop), now: at(10))

        XCTAssertNil(store.sessions.first?.attention)
        XCTAssertEqual(store.sessions.first?.state, .done)
    }

    func testAQuestionAnnouncesItselfLikeAnApproval() {
        let store = makeStore()
        var announced: [AgentSession] = []
        store.onNeedsYou = { announced.append($0) }

        store.apply(event(.toolStarted, toolName: "AskUserQuestion", toolSummary: "Question: Tabs or spaces?",
                          toolDetail: "Tabs or spaces?", attention: .question(count: 1, multiSelect: false)), now: t0)

        XCTAssertEqual(announced.count, 1)
        XCTAssertEqual(announced.first?.attention, .question(count: 1, multiSelect: false))
    }

    // MARK: - activity and activityDetail move together

    func testTheDetailFollowsTheHeadline() {
        let store = makeStore()
        store.apply(event(.toolStarted, toolName: "Bash", toolSummary: "Warm the cache", toolDetail: "swift build"), now: t0)
        XCTAssertEqual(store.sessions.first?.activityDetail, "swift build")

        store.apply(event(.toolStarted, toolName: "Grep", toolSummary: "Grep AgentEvent"), now: at(1))
        XCTAssertEqual(store.sessions.first?.activity, "Grep AgentEvent")
        XCTAssertNil(store.sessions.first?.activityDetail, "a Grep has no detail; the Bash's must not linger")
    }

    func testAPostToolUseWithoutASummaryLeavesBothAlone() {
        let store = makeStore()
        store.apply(event(.toolStarted, toolName: "Bash", toolSummary: "Warm the cache", toolDetail: "swift build"), now: t0)
        store.apply(event(.toolFinished, toolName: "Bash"), now: at(1))
        XCTAssertEqual(store.sessions.first?.activity, "Warm the cache")
        XCTAssertEqual(store.sessions.first?.activityDetail, "swift build")
    }

    // MARK: - A call the helper cut that shows nothing (release 4.5 fix list, 9)

    private func cutCall(_ kind: AgentEvent.Kind) -> AgentEvent {
        event(kind, toolName: "Bash", toolDetail: AgentToolSummary.truncationNotice)
    }

    /// Everything the app says of the store's one session outside a held request.
    private func words(_ store: AgentSessionStore) throws -> [String] {
        let session = try XCTUnwrap(store.sessions.first)
        return [
            UsageNotifier.needsYouBanner(for: session).body,
            AgentRowText.rowSubtitle(for: session, providerTab: false, now: at(9)),
            AgentRowText.badgedSubtitle(for: session, now: at(9)),
            AgentRowText.accessibilityLabel(for: session, now: at(9)),
        ]
    }

    /// Also when the wait is told by a `Notification`, which names no tool.
    func testASessionThatWaitsOnACutCallSaysItWasCutAndNotTheCallBefore() throws {
        for asks in [cutCall(.permissionRequested), event(.notificationPermission)] {
            let store = makeStore()
            store.apply(event(.toolStarted, toolName: "Bash", toolSummary: "npm test", toolDetail: "npm test -q"), now: t0)
            store.apply(cutCall(.toolStarted), now: at(1))
            store.apply(asks, now: at(2))
            for line in try words(store) {
                XCTAssertTrue(line.contains(AgentToolSummary.truncationNotice), line)
                XCTAssertFalse(line.contains("npm test"), line)
            }
            let published = StatusFileWriter.AgentSummary(sessions: store.sessions).sessions
            XCTAssertEqual(published.map(\.activity), [nil], "status.json says neither the notice nor the call before")
        }
    }

    func testTheNoticeOfACutCallIsGoneWhenTheAgentWorksAgain() throws {
        let next: [(AgentEvent, activity: String?)] = [
            (event(.toolStarted, toolName: "Grep", toolSummary: "Grep AgentEvent"), "Grep AgentEvent"),
            (event(.toolFinished, toolName: "Bash", toolSummary: "npm test"), "npm test"),
            (event(.toolStarted, toolName: "SomethingNew"), nil),
            (event(.toolFinished, toolName: "SomethingNew"), nil),
        ]
        for (event, activity) in next {
            let store = makeStore()
            store.apply(cutCall(.permissionRequested), now: t0)
            store.apply(event, now: at(1))
            let session = try XCTUnwrap(store.sessions.first)
            XCTAssertEqual(session.state, .working)
            XCTAssertEqual(session.activity, activity)
            XCTAssertNil(session.activityDetail)
            XCTAssertEqual(AgentRowText.rowSubtitle(for: session, providerTab: false, now: at(1)), activity ?? "Working")
        }
    }

    /// The next call shows nothing and arrived whole: the notice is not about it.
    func testTheNoticeOfACutCallDoesNotStandUnderTheNextRequest() throws {
        let store = makeStore()
        store.apply(cutCall(.permissionRequested), now: t0)
        store.apply(event(.permissionRequested, toolName: "SomethingNew"), now: at(1))
        XCTAssertEqual(try words(store).first, "Waiting for your approval.")
        XCTAssertNil(store.sessions.first?.activityDetail)
    }

    /// `PostToolUse` is cut for what the call gave back too, when the call itself was short.
    func testACallCutAtItsEndLeavesTheRowAsItIs() {
        let store = makeStore()
        store.apply(event(.toolStarted, toolName: "Bash", toolSummary: "npm test", toolDetail: "npm test -q"), now: t0)
        store.apply(cutCall(.toolFinished), now: at(1))
        XCTAssertEqual(store.sessions.first?.activity, "npm test")
        XCTAssertEqual(store.sessions.first?.activityDetail, "npm test -q")
    }
}
