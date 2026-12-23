import AppKit
import XCTest
@testable import Omelette

@MainActor
final class PermissionBrokerTests: XCTestCase {
    private var directory: URL!
    private var store: AgentSessionStore!
    private var traces: AgentRowTraces!
    private var presence: PresenceMonitor!
    private var frontmost: PresenceMonitor.Frontmost? = (1, "com.other.app")   // "the user is elsewhere"
    private var featureEnabled = true
    private var hostVisible = true
    private var peers: [Int32] = []
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let iterm = AgentHostInfo(pid: 4242, bundleID: "com.googlecode.iterm2", tty: "/dev/ttys004")

    // The async overrides are what let a @MainActor test class touch its own
    // properties here; the synchronous ones are nonisolated and warn.
    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PermissionBrokerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = AgentSessionStore(historyURL: directory.appendingPathComponent("agent-sessions.jsonl"))
        presence = PresenceMonitor(frontmost: { [weak self] in self?.frontmost }, hostHasVisibleWindow: { [weak self] _ in self?.hostVisible ?? true })
        traces = AgentRowTraces(after: { _, _ in }, announce: { _ in })
    }

    override func tearDown() async throws {
        for peer in peers { close(peer) }
        peers = []
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeBroker(holdWindow: TimeInterval = PermissionBroker.holdWindow, recheckInterval: TimeInterval = 1) -> PermissionBroker {
        PermissionBroker(store: store, presence: presence, featureEnabled: { [weak self] in self?.featureEnabled ?? true }, holdWindow: holdWindow, recheckInterval: recheckInterval, traces: traces)
    }

    private func event(host: AgentHostInfo? = nil, sessionID: String = "s1", requestID: String = AgentFixture.requestID) -> AgentEvent {
        AgentEvent(source: .claude, kind: .permissionRequested, sessionID: sessionID,
                   cwd: "/Users/tester/Projects/alpha", toolName: "Bash", toolSummary: "Bash: rm -rf build",
                   isSubagent: false, host: host ?? iterm, receivedAt: t0, requestID: requestID)
    }

    /// A reply on a socketpair; the peer end is read to see what was written.
    private func reply(_ requestID: String = AgentFixture.requestID) -> (AgentReply, Int32) {
        let pair = AgentFixture.replyPair(requestID: requestID)
        peers.append(pair.peer)
        return (pair.reply, pair.peer)
    }

    private func line(_ peer: Int32, timeout: TimeInterval = 0.2) -> String? {
        AgentSocketTestClient.readLine(peer, timeout: timeout)
    }

    // MARK: - The timeout chain (spec rule 5)

    func testTheAppGivesUpBeforeTheHelperAndTheHook() {
        // The helper's own 140 s and the hook's 150 s live in other targets and in the
        // installer template; this pins the app-side half of the chain so a later
        // edit cannot quietly make the app the last to give up.
        XCTAssertLessThan(PermissionBroker.holdWindow, AgentEventServer.defaultHoldTimeout)
        XCTAssertLessThan(AgentEventServer.defaultHoldTimeout, 150)
    }

    // MARK: - The pure rule

    func testShouldHoldTable() {
        // (userAtHost, featureEnabled, hasHost) → hold?
        let table: [(Bool, Bool, Bool, Bool)] = [
            (false, true, true, true),     // away, on, known host → hold
            (true, true, true, false),     // at the terminal → release, Claude prompts there
            (false, false, true, false),   // feature off → observe only
            (false, true, false, false),   // no host info (passive / unknown) → release
            (true, false, false, false),
        ]
        for (userAtHost, enabled, hasHost, expected) in table {
            XCTAssertEqual(PermissionBroker.shouldHold(userAtHost: userAtHost, featureEnabled: enabled, hasHost: hasHost), expected,
                           "userAtHost=\(userAtHost) enabled=\(enabled) hasHost=\(hasHost)")
        }
    }

    // Owner 2026-10-30: Allow / Deny cannot answer a multiple-choice question or approve a
    // plan, so those two tools are never held; the terminal asks as usual.

    func testAQuestionIsNeverAnsweredWithAllowOrDeny() {
        XCTAssertFalse(PermissionBroker.isAnswerable(toolName: "AskUserQuestion"))
    }

    func testAPlanIsNeverAnsweredWithAllowOrDeny() {
        XCTAssertFalse(PermissionBroker.isAnswerable(toolName: "ExitPlanMode"))
    }

    func testAnOrdinaryToolIsStillAnsweredWithAllowOrDeny() {
        XCTAssertTrue(PermissionBroker.isAnswerable(toolName: "Bash"))
    }

    // MARK: - register

    func testHoldsWhenTheUserIsAwayAndPublishesPending() {
        let broker = makeBroker()
        var announced: [PendingPermission] = []
        broker.onPending = { announced.append($0) }
        let (reply, peer) = reply()

        broker.register(event: event(), reply: reply, session: nil, now: t0)

        XCTAssertEqual(broker.pending.count, 1)
        let request = broker.pending[0]
        XCTAssertEqual(request.id, AgentFixture.requestID)
        XCTAssertEqual(request.sessionID, "claude:s1")
        XCTAssertEqual(request.toolName, "Bash")
        XCTAssertEqual(request.toolSummary, "Bash: rm -rf build")
        XCTAssertEqual(request.receivedAt, t0)
        XCTAssertEqual(request.expiresAt, t0.addingTimeInterval(120))
        XCTAssertEqual(announced, [request])
        XCTAssertEqual(broker.pending(for: "claude:s1"), request)
        XCTAssertFalse(reply.isSettled)
        XCTAssertNil(line(peer), "nothing goes to the helper while held")
    }

    /// Replaces "a held request for a question carries its attention": owner 2026-10-30, a
    /// question or a plan is never held.
    func testARequestForAQuestionOrAPlanGoesBackToTheTerminalAtOnce() {
        let questions: [(tool: String, attention: AgentAttention)] = [
            ("AskUserQuestion", .question(count: 1, multiSelect: false)),
            ("ExitPlanMode", .plan),
        ]
        for (tool, attention) in questions {
            let broker = makeBroker()
            var announced = 0
            broker.onPending = { _ in announced += 1 }
            let (reply, peer) = reply()
            let event = AgentEvent(
                source: .claude, kind: .permissionRequested, sessionID: "s1",
                cwd: "/Users/tester/Projects/alpha", toolName: tool,
                toolSummary: "Question: Tabs or spaces?", toolDetail: "Tabs or spaces?",
                attention: attention,
                isSubagent: false, host: iterm, receivedAt: t0, requestID: AgentFixture.requestID
            )

            broker.register(event: event, reply: reply, session: nil, now: t0)

            XCTAssertTrue(broker.pending.isEmpty, "\(tool) is not held")
            XCTAssertEqual(announced, 0, "\(tool): no Allow / Deny banner")
            XCTAssertEqual(
                line(peer), #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":null}"#,
                "\(tool): released with no decision, so the terminal asks"
            )
            XCTAssertEqual(broker.releasedForPresenceCount, 0, "\(tool): not a presence release")
        }
    }

    func testAHeldRequestCarriesTheFullTextAsWellAsTheHeadline() {
        let broker = makeBroker()
        let (reply, _) = reply()
        let event = AgentEvent(
            source: .claude, kind: .permissionRequested, sessionID: "s1",
            cwd: "/Users/tester/Projects/alpha", toolName: "Bash",
            toolSummary: "Clear the derived data", toolDetail: "rm -rf build/DerivedData",
            isSubagent: false, host: iterm, receivedAt: t0, requestID: AgentFixture.requestID
        )
        broker.register(event: event, reply: reply, session: nil, now: t0)
        XCTAssertEqual(broker.pending.first?.toolSummary, "Clear the derived data")
        XCTAssertEqual(broker.pending.first?.detail, "rm -rf build/DerivedData")
    }

    func testAHeldRequestSaysWhetherItsSummaryIsTheAgentsOwnDescription() {
        for described in [true, false] {
            let broker = makeBroker()
            let (reply, _) = reply()
            let event = AgentEvent(
                source: .claude, kind: .permissionRequested, sessionID: "s1", cwd: nil, toolName: "Bash",
                toolSummary: "Clear the derived data", toolDetail: "rm -rf build",
                toolSummaryIsDescription: described, isSubagent: false, host: iterm, receivedAt: t0,
                requestID: AgentFixture.requestID
            )
            broker.register(event: event, reply: reply, session: nil, now: t0)
            XCTAssertEqual(broker.pending.first?.summaryIsDescription, described)
        }
    }

    func testAHeldRequestCarriesHowItsCallRuns() {
        let broker = makeBroker()
        let (reply, _) = reply()
        let event = AgentEvent(
            source: .claude, kind: .permissionRequested, sessionID: "s1", cwd: nil, toolName: "Bash",
            toolSummary: "make", toolRunMarks: AgentRunMarks(sandboxOff: true), isSubagent: false,
            host: iterm, receivedAt: t0, requestID: AgentFixture.requestID
        )
        broker.register(event: event, reply: reply, session: nil, now: t0)
        XCTAssertEqual(broker.pending.first?.runMarks, AgentRunMarks(sandboxOff: true))
    }

    func testRegisterBeforeTheStoreKnowsTheSessionStillLandsThePendingID() {
        // Bootstrap order: register, then apply.
        let broker = makeBroker()
        let (reply, _) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        XCTAssertTrue(store.sessions.isEmpty)

        store.apply(event(), now: t0)

        XCTAssertEqual(store.sessions.first?.pendingPermissionID, AgentFixture.requestID)
        XCTAssertEqual(store.sessions.first?.state, .needsYou)
    }

    func testPendingIsVisibleInsideOnNeedsYouWhenRegisteredFirst() {
        let broker = makeBroker()
        var seenPending: PendingPermission?? = .none
        store.onNeedsYou = { [broker] session in seenPending = .some(broker.pending(for: session.id)) }
        let (reply, _) = reply()

        broker.register(event: event(), reply: reply, session: nil, now: t0)
        store.apply(event(), now: t0)

        XCTAssertEqual(seenPending??.id, AgentFixture.requestID, "the notifier vetoes the plain banner through pending(for:)")
    }

    func testReleasesAtOnceWhenTheUserIsAtTheHost() {
        frontmost = (4242, "com.googlecode.iterm2")
        let broker = makeBroker()
        var announced = 0
        broker.onPending = { _ in announced += 1 }
        let (reply, peer) = reply()

        broker.register(event: event(), reply: reply, session: nil, now: t0)

        XCTAssertTrue(broker.pending.isEmpty)
        XCTAssertEqual(announced, 0)
        XCTAssertEqual(line(peer), #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":null}"#)
        XCTAssertEqual(broker.releasedForPresenceCount, 1)
        XCTAssertNil(store.sessions.first?.pendingPermissionID)
    }

    func testHoldsWhenTheHostIsFrontmostButTheScreenIsLocked() {
        frontmost = (4242, "com.googlecode.iterm2")
        presence.setLocked(true)
        let broker = makeBroker()
        let (reply, _) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        XCTAssertEqual(broker.pending.count, 1)
    }

    func testFeatureOffReleasesWithoutCountingPresence() {
        featureEnabled = false
        let broker = makeBroker()
        let (reply, peer) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        XCTAssertTrue(broker.pending.isEmpty)
        XCTAssertEqual(line(peer), #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":null}"#)
        XCTAssertEqual(broker.releasedForPresenceCount, 0)
    }

    func testNoHostAnywhereReleases() {
        let broker = makeBroker()
        let (reply, peer) = reply()
        broker.register(event: event(host: AgentHostInfo.none), reply: reply, session: nil, now: t0)
        XCTAssertTrue(broker.pending.isEmpty)
        XCTAssertNotNil(line(peer))
    }

    func testFallsBackToTheStoredSessionHostWhenTheEventHasNone() {
        let broker = makeBroker()
        let session = Fixture.agentSession(sessionID: "s1", host: iterm)
        let (reply, _) = reply()
        broker.register(event: event(host: AgentHostInfo.none), reply: reply, session: session, now: t0)
        XCTAssertEqual(broker.pending.count, 1, "the store remembers the terminal from earlier hooks")
    }

    func testAnEventWithoutARequestIDIsReleasedNotHeld() {
        let broker = makeBroker()
        let reply = AgentReply(requestID: nil)   // v1 helper: the server already answered
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        XCTAssertTrue(broker.pending.isEmpty)
    }

    func testASecondRequestForTheSameSessionExpiresTheFirst() {
        let broker = makeBroker()
        var resolved: [(String, PermissionResolution)] = []
        broker.onResolved = { resolved.append(($0.id, $1)) }
        let first = reply("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        let second = reply("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")

        broker.register(event: event(requestID: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"), reply: first.0, session: nil, now: t0)
        broker.register(event: event(requestID: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"), reply: second.0, session: nil, now: t0.addingTimeInterval(1))

        XCTAssertEqual(broker.pending.map(\.id), ["bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"])
        XCTAssertEqual(resolved.map(\.0), ["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"])
        XCTAssertEqual(resolved.first?.1, .expired)
        XCTAssertNotNil(line(first.1))
        XCTAssertNil(line(second.1))
    }

    func testPendingIsNewestFirstAcrossSessions() {
        let broker = makeBroker()
        let a = reply("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        let b = reply("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")
        broker.register(event: event(sessionID: "s1", requestID: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"), reply: a.0, session: nil, now: t0)
        broker.register(event: event(sessionID: "s2", requestID: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"), reply: b.0, session: nil, now: t0.addingTimeInterval(1))
        XCTAssertEqual(broker.pending.map(\.sessionID), ["claude:s2", "claude:s1"])
        XCTAssertEqual(broker.pending(for: "claude:s1")?.id, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        XCTAssertNil(broker.pending(for: "claude:s9"))
    }

    // MARK: - answer / release / expiry

    func testAnswerAllowWritesOnceClearsTheStoreAndResolvesAfterRemoval() {
        let broker = makeBroker()
        var resolved: [(PendingPermission, PermissionResolution, Int)] = []
        broker.onResolved = { [broker] request, why in resolved.append((request, why, broker.pending.count)) }
        let (reply, peer) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        store.apply(event(), now: t0)
        XCTAssertEqual(store.sessions.first?.pendingPermissionID, AgentFixture.requestID)

        broker.answer(id: AgentFixture.requestID, .allow)
        broker.answer(id: AgentFixture.requestID, .deny)     // duplicate: ignored
        broker.answer(id: "nope", .allow)                     // unknown: ignored

        XCTAssertEqual(line(peer), #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":"allow"}"#)
        var byte: UInt8 = 0
        XCTAssertEqual(read(peer, &byte, 1), 0, "one line, then EOF")
        XCTAssertTrue(broker.pending.isEmpty)
        XCTAssertEqual(broker.answeredCount, 1)
        XCTAssertEqual(resolved.count, 1)
        XCTAssertEqual(resolved.first?.1, .answered(.allow))
        XCTAssertEqual(resolved.first?.2, 0, "onResolved runs after the request left pending")
        XCTAssertNil(store.sessions.first?.pendingPermissionID)
        XCTAssertEqual(store.sessions.first?.state, .working, "answered: nobody waits for the user any more")
    }

    func testDenyIsWrittenAsDeny() {
        let broker = makeBroker()
        let (reply, peer) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        broker.answer(id: AgentFixture.requestID, .deny)
        XCTAssertEqual(line(peer), #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":"deny"}"#)
    }

    func testReleaseWritesNoDecisionAndCountsPresence() {
        let broker = makeBroker()
        var resolved: [PermissionResolution] = []
        broker.onResolved = { resolved.append($1) }
        let (reply, peer) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)

        broker.release(id: AgentFixture.requestID)
        broker.release(id: AgentFixture.requestID)

        XCTAssertEqual(line(peer), #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":null}"#)
        XCTAssertEqual(resolved, [.releasedForPresence])
        XCTAssertEqual(broker.releasedForPresenceCount, 1)
        XCTAssertTrue(broker.pending.isEmpty)
    }

    func testReleaseAllForSessionLeavesOtherSessionsAlone() {
        let broker = makeBroker()
        let a = reply("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        let b = reply("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")
        broker.register(event: event(sessionID: "s1", requestID: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"), reply: a.0, session: nil, now: t0)
        broker.register(event: event(sessionID: "s2", requestID: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"), reply: b.0, session: nil, now: t0)

        broker.releaseAll(for: "claude:s1")

        XCTAssertEqual(broker.pending.map(\.sessionID), ["claude:s2"])
        XCTAssertNotNil(line(a.1))
        XCTAssertNil(line(b.1))
    }

    func testUnlockingWithTheHostAlreadyInFrontReleasesTheHold() {
        // Locked with iTerm in front: the request is held (spec table). Unlocking
        // puts iTerm back in front, so the hold ends now — not at the 120 s expiry.
        frontmost = (4242, "com.googlecode.iterm2")
        presence.setLocked(true)
        let broker = makeBroker()
        var resolved: [PermissionResolution] = []
        broker.onResolved = { resolved.append($1) }
        let (reply, peer) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        XCTAssertEqual(broker.pending.count, 1)

        presence.setLocked(false)

        XCTAssertTrue(broker.pending.isEmpty)
        XCTAssertEqual(resolved, [.releasedForPresence])
        XCTAssertEqual(broker.releasedForPresenceCount, 1)
        XCTAssertEqual(line(peer), #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":null}"#)
    }

    func testARepeatedRequestIDIsReleasedNotHeldTwice() {
        // 128 random bits never repeat by accident; a repeat is a replay. Overwriting
        // the entry would leave a phantom row in `pending` that nothing can resolve.
        let broker = makeBroker()
        let first = reply()
        let second = reply()
        broker.register(event: event(sessionID: "s1"), reply: first.0, session: nil, now: t0)
        broker.register(event: event(sessionID: "s2"), reply: second.0, session: nil, now: t0)

        XCTAssertEqual(broker.pending.map(\.sessionID), ["claude:s1"])
        XCTAssertNotNil(line(second.1), "the newcomer is released without a decision")
        XCTAssertNil(line(first.1), "the original hold is untouched")

        broker.answer(id: AgentFixture.requestID, .deny)
        XCTAssertTrue(broker.pending.isEmpty, "no phantom row survives the answer")
    }

    func testAMinimisedTerminalIsHeldAndUnminimisingReleasesOnTheRecheck() async throws {
        // iTerm2 is frontmost the whole time; only its window comes and goes.
        frontmost = (4242, "com.googlecode.iterm2")
        hostVisible = false
        let broker = makeBroker(recheckInterval: 0.05)
        var resolved: [PermissionResolution] = []
        broker.onResolved = { resolved.append($1) }
        let (reply, peer) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        XCTAssertEqual(broker.pending.count, 1, "no window on screen: the user is not at the terminal")

        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(broker.pending.count, 1, "still hidden: the recheck leaves the hold alone")

        hostVisible = true
        for _ in 0..<500 where !broker.pending.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertTrue(broker.pending.isEmpty, "the terminal is visible again: released without a decision")
        XCTAssertEqual(resolved, [.releasedForPresence])
        XCTAssertEqual(broker.releasedForPresenceCount, 1)
        XCTAssertEqual(line(peer), #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":null}"#)
    }

    func testActivatingTheHostAppReleasesItsSessions() {
        let broker = makeBroker()
        let mine = AgentHostInfo(pid: 777, bundleID: "com.apple.Terminal", tty: nil)
        let a = reply("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        let b = reply("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")
        broker.register(event: event(host: mine, sessionID: "s1", requestID: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"), reply: a.0, session: nil, now: t0)
        broker.register(event: event(sessionID: "s2", requestID: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"), reply: b.0, session: nil, now: t0)

        presence.onActivation?((777, "com.apple.Terminal"))

        XCTAssertEqual(broker.pending.map(\.sessionID), ["claude:s2"])
        XCTAssertEqual(broker.releasedForPresenceCount, 1)
        XCTAssertNotNil(line(a.1))
    }

    func testExpiryReleasesWithNoDecisionAndReportsExpired() async throws {
        let broker = makeBroker(holdWindow: 0.2)
        var resolved: [(PermissionResolution, Int)] = []
        broker.onResolved = { [broker] _, why in resolved.append((why, broker.pending.count)) }
        let (reply, peer) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        store.apply(event(), now: t0)

        // Until the 0.2 s hold window has run out, polled rather than one fixed wait.
        for _ in 0..<500 where !broker.pending.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertTrue(broker.pending.isEmpty)
        XCTAssertEqual(broker.expiredCount, 1)
        XCTAssertEqual(resolved.map(\.0), [.expired])
        XCTAssertEqual(resolved.first?.1, 0)
        XCTAssertEqual(line(peer), #"{"v":2,"request_id":"0123456789abcdef0123456789abcdef","decision":null}"#)
        XCTAssertNil(store.sessions.first?.pendingPermissionID)

        broker.answer(id: AgentFixture.requestID, .allow)   // stale click after expiry: ignored
        XCTAssertEqual(broker.answeredCount, 0)
    }

    func testAnsweringCancelsTheExpiry() async throws {
        let broker = makeBroker(holdWindow: 0.2)
        var resolved: [PermissionResolution] = []
        broker.onResolved = { resolved.append($1) }
        let (reply, _) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        broker.answer(id: AgentFixture.requestID, .allow)

        try await Task.sleep(nanoseconds: 400_000_000)

        XCTAssertEqual(resolved, [.answered(.allow)])
        XCTAssertEqual(broker.expiredCount, 0)
    }

    func testAHelperThatHangsUpIsResolvedAsExpired() async throws {
        let broker = makeBroker()
        var resolved: [PermissionResolution] = []
        broker.onResolved = { resolved.append($1) }
        let (reply, _) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)

        reply.peerClosed()   // what the server calls when it reads EOF from the helper
        // One main-actor hop away; poll instead of trusting a fixed sleep.
        for _ in 0..<500 where !broker.pending.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertTrue(broker.pending.isEmpty)
        XCTAssertEqual(resolved, [.expired])
        XCTAssertEqual(broker.expiredCount, 1)
    }

    func testNothingIsPersisted() {
        // Spec rule 4: pending requests live in memory only.
        let broker = makeBroker()
        let (reply, _) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        XCTAssertEqual(contents, [], "the broker wrote \(contents)")
    }

    // MARK: - featureIsUsable

    func testTheFeatureNeedsTheSwitchAndOneUsableHook() {
        func usable(
            _ setting: Bool, _ claude: HookInstallStatus, _ codex: HookInstallStatus,
            _ trust: AgentHooksInstaller.CodexTrustStatus
        ) -> Bool {
            PermissionBroker.featureIsUsable(
                settingEnabled: setting, claudeHooks: claude, codexHooks: codex, codexTrust: trust
            )
        }
        let awaiting = AgentHooksInstaller.CodexTrustStatus.awaitingTrust(untrusted: ["PermissionRequest"])

        XCTAssertTrue(usable(true, .installed, .notInstalled, awaiting), "Claude alone is enough")
        XCTAssertTrue(usable(true, .notInstalled, .installed, .trusted), "Codex alone is enough")
        XCTAssertTrue(usable(true, .installed, .installed, .trusted))

        XCTAssertFalse(usable(false, .installed, .installed, .trusted), "the switch is off")
        XCTAssertFalse(usable(true, .notInstalled, .notInstalled, .trusted))
        XCTAssertFalse(usable(true, .outdated, .outdated, .trusted), "an outdated hook has the wrong timeout")
        XCTAssertFalse(
            usable(true, .notInstalled, .installed, awaiting),
            "an untrusted Codex hook is one Codex refuses to run"
        )
        XCTAssertFalse(usable(true, .conflict("x"), .notInstalled, .trusted))
    }

    // MARK: - The line a hold leaves (UX pass 2026-12-23 § U1, O21)

    func testEveryEndOfAHoldLeavesItsLineOnTheRow() {
        let ends: [(AgentRowTrace.Kind, @MainActor (PermissionBroker) -> Void)] = [
            (.allowed, { $0.answer(id: AgentFixture.requestID, .allow) }),
            (.denied, { $0.answer(id: AgentFixture.requestID, .deny) }),
            (.backInTerminal, { $0.release(id: AgentFixture.requestID) }),
        ]
        for (kind, end) in ends {
            traces.clear("claude:s1")
            let broker = makeBroker()
            let (reply, _) = reply()
            broker.register(event: event(), reply: reply, session: nil, now: t0)
            XCTAssertNil(traces.bySession["claude:s1"], "nothing while it is held")
            end(broker)
            XCTAssertEqual(traces.bySession["claude:s1"]?.kind, kind)
            XCTAssertEqual(traces.bySession["claude:s1"]?.request?.id, AgentFixture.requestID)
        }
    }

    func testAHoldReplacedByTheNextOneWentBackToTheTerminal() {
        let broker = makeBroker()
        let second = String(repeating: "b", count: 32)
        let (first, _) = reply()
        let (next, _) = reply(second)
        broker.register(event: event(), reply: first, session: nil, now: t0)
        broker.register(event: event(requestID: second), reply: next, session: nil, now: t0)
        XCTAssertEqual(traces.bySession["claude:s1"]?.kind, .backInTerminal)
        XCTAssertEqual(broker.pending(for: "claude:s1")?.id, second)
    }

    /// Two agents ask at once and one is answered in its terminal: the other row is untouched.
    func testOneSessionsLineLeavesAnothersHoldAlone() {
        let broker = makeBroker()
        let second = String(repeating: "b", count: 32)
        let (first, _) = reply()
        let (other, _) = reply(second)
        broker.register(event: event(), reply: first, session: nil, now: t0)
        broker.register(event: event(sessionID: "s2", requestID: second), reply: other, session: nil, now: t0)
        broker.release(id: AgentFixture.requestID)
        XCTAssertEqual(traces.bySession["claude:s1"]?.kind, .backInTerminal)
        XCTAssertNil(traces.bySession["claude:s2"])
        XCTAssertEqual(broker.pending(for: "claude:s2")?.id, second)
    }

    func testARequestThatWasNeverHeldLeavesNoLine() {
        featureEnabled = false
        let broker = makeBroker()
        let (reply, _) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        XCTAssertTrue(traces.bySession.isEmpty)
    }

    // MARK: - An answer ends the wait (UX pass 2026-12-23 § U1, O21)

    private static let everyReader: Set<String> = [
        "the menu bar's pill", "the floating window", "the pet", "the ears", "the tile's dot", "the row's badge",
        "status.json", "brioche status", "get_agents", "the needs-you banner",
    ]

    /// Who still says that claude:s1 waits, asked about the store as it stands.
    private func readersThatSeeAWait(now: Date) -> Set<String> {
        let sessions = store.sessions
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let mood = PetMoodInput(
            sessions: sessions, services: [], finalWarning: 90, enabledIDs: nil, claudeBinaryFound: true, keepAwake: .idle
        )
        let ears = IslandEarRules.ears(
            IslandEarInput(mood: mood, mode: .used, petOn: true, showsEars: true, statusItemShown: true, earHeight: 32),
            now: now, calendar: calendar, locale: Locale(identifier: "en_US_POSIX")
        )
        let summary = StatusFileWriter.AgentSummary(sessions: sessions)
        let written = StatusSnapshot.Agents(
            needsYou: summary.needsYou, working: summary.working, sessions: summary.sessions
        )
        var readers: Set<String> = []
        if store.needsYouCount > 0 { readers.insert("the menu bar's pill") }
        if FloatingMiniLayout.agents(sessions)?.text == "1 needs you" { readers.insert("the floating window") }
        if case .needsYou = PetMoodRules.mood(mood, now: now, calendar: calendar) { readers.insert("the pet") }
        if ears.left != nil { readers.insert("the ears") }
        if ProviderGridRules.showsWaitingDot(serviceID: "claude", waiting: store.roster.waiting) {
            readers.insert("the tile's dot")
        }
        if sessions.contains(where: { AgentRowText.carriesAction($0) }) { readers.insert("the row's badge") }
        if written.needsYou > 0 || written.sessions.contains(where: { $0.state == "needsYou" }) {
            readers.insert("status.json")
        }
        if StatusText.agentsLine(written) == "Agents: 1 needs you" { readers.insert("brioche status") }
        if MCPSummary.countPhrase(needsYou: written.needsYou, working: written.working).hasPrefix("1 session needs") {
            readers.insert("get_agents")
        }
        if AgentNotificationRules.resolvedSessionIDs(notified: ["claude:s1"], sessions: sessions).isEmpty {
            readers.insert("the needs-you banner")
        }
        return readers
    }

    func testAnAnswerEndsTheWaitWhereverItIsCounted() {
        for decision in [PermissionDecision.allow, .deny] {
            store = AgentSessionStore(historyURL: directory.appendingPathComponent("\(decision.rawValue).jsonl"))
            let broker = makeBroker()
            let (reply, _) = reply()
            broker.register(event: event(), reply: reply, session: nil, now: t0)
            store.apply(event(), now: t0)
            XCTAssertEqual(readersThatSeeAWait(now: t0), Self.everyReader)

            let answeredAt = t0.addingTimeInterval(40)
            broker.answer(id: AgentFixture.requestID, decision, now: answeredAt)

            XCTAssertEqual(readersThatSeeAWait(now: answeredAt), [], decision.rawValue)
            XCTAssertEqual(store.sessions.first?.state, .working)
            XCTAssertEqual(store.sessions.first?.stateSince, answeredAt, "the row counts from the answer")
            XCTAssertNil(store.sessions.first?.pendingPermissionID)
        }
    }

    func testAnAnsweredSessionNoLongerLeadsTheWaits() {
        let broker = makeBroker()
        let (reply, _) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        store.apply(event(), now: t0)
        store.apply(event(sessionID: "s2", requestID: String(repeating: "b", count: 32)), now: t0.addingTimeInterval(30))
        XCTAssertEqual(AgentsSection.rows(store.sessions, grouped: true).map(\.sessionID), ["s1", "s2"])

        broker.answer(id: AgentFixture.requestID, .allow, now: t0.addingTimeInterval(40))

        XCTAssertEqual(AgentsSection.rows(store.sessions, grouped: true).map(\.sessionID), ["s2", "s1"])
    }

    /// The agent asks in the terminal now: the user is still the one it waits for.
    func testARequestThatGoesBackToTheTerminalLeavesTheWaitAsItWas() {
        let broker = makeBroker()
        let second = String(repeating: "b", count: 32)
        let (first, _) = reply()
        let (next, _) = reply(second)
        broker.register(event: event(), reply: first, session: nil, now: t0)
        store.apply(event(), now: t0)
        // The next request of the same session: the first one ends as expired.
        broker.register(event: event(requestID: second), reply: next, session: nil, now: t0.addingTimeInterval(5))
        XCTAssertEqual(store.sessions.first?.stateSince, t0)
        broker.release(id: second)
        XCTAssertNil(store.sessions.first?.pendingPermissionID)
        XCTAssertEqual(store.sessions.first?.state, .needsYou)
        XCTAssertEqual(store.sessions.first?.stateSince, t0)
        XCTAssertEqual(readersThatSeeAWait(now: t0.addingTimeInterval(10)), Self.everyReader)
    }

    func testTheNextEventStillDecidesWhatTheSessionDoes() {
        let broker = makeBroker()
        let (reply, _) = reply()
        broker.register(event: event(), reply: reply, session: nil, now: t0)
        store.apply(event(), now: t0)
        broker.answer(id: AgentFixture.requestID, .deny, now: t0.addingTimeInterval(1))
        store.apply(
            AgentEvent(source: .claude, kind: .stop, sessionID: "s1", cwd: nil, toolName: nil, toolSummary: nil,
                       isSubagent: false, host: iterm, receivedAt: t0),
            now: t0.addingTimeInterval(2)
        )
        XCTAssertEqual(store.sessions.first?.state, .done)
    }

    // MARK: Waits an answer does not end

    private func other(_ kind: AgentEvent.Kind, isSubagent: Bool = false) -> AgentEvent {
        AgentEvent(source: .claude, kind: kind, sessionID: "s1", cwd: nil, toolName: isSubagent ? "Bash" : nil,
                   toolSummary: isSubagent ? "npm test" : nil, isSubagent: isSubagent, host: iterm, receivedAt: t0,
                   requestID: isSubagent ? AgentFixture.requestID : nil)
    }

    /// The store ignores a subagent's request, but the prompt it raises reaches the parent's row.
    func testASubagentsAnswerEndsTheWaitItsOwnRequestBegan() {
        let broker = makeBroker()
        let (reply, _) = reply()
        store.apply(other(.promptSubmitted), now: t0.addingTimeInterval(-60))
        broker.register(event: other(.permissionRequested, isSubagent: true), reply: reply, session: store.sessions.first, now: t0)
        store.apply(other(.notificationPermission), now: t0.addingTimeInterval(6))
        XCTAssertEqual(store.sessions.first?.state, .needsYou)
        broker.answer(id: AgentFixture.requestID, .allow, now: t0.addingTimeInterval(10))
        XCTAssertEqual(store.sessions.first?.state, .working)
    }

    func testASubagentsAnswerLeavesItsParentsOlderWait() {
        let broker = makeBroker()
        let (reply, _) = reply()
        store.apply(other(.notificationPermission), now: t0.addingTimeInterval(-30))
        broker.register(event: other(.permissionRequested, isSubagent: true), reply: reply, session: store.sessions.first, now: t0)
        broker.answer(id: AgentFixture.requestID, .allow, now: t0.addingTimeInterval(10))
        XCTAssertEqual(store.sessions.first?.state, .needsYou)
        XCTAssertEqual(store.sessions.first?.stateSince, t0.addingTimeInterval(-30))
        XCTAssertNil(store.sessions.first?.pendingPermissionID)
    }

    func testAnOpenQuestionOutlivesTheAnswerToAnotherRequest() {
        let broker = makeBroker()
        let (reply, _) = reply()
        store.apply(
            AgentEvent(source: .claude, kind: .toolStarted, sessionID: "s1", cwd: nil, toolName: "AskUserQuestion",
                       toolSummary: "Question: Ship today?", attention: .question(count: 1, multiSelect: false),
                       isSubagent: false, host: iterm, receivedAt: t0),
            now: t0.addingTimeInterval(-30)
        )
        broker.register(event: event(), reply: reply, session: store.sessions.first, now: t0)
        store.apply(event(), now: t0)
        broker.answer(id: AgentFixture.requestID, .allow, now: t0.addingTimeInterval(10))
        XCTAssertEqual(store.sessions.first?.state, .needsYou, "the question is still open in the terminal")
        XCTAssertEqual(store.sessions.first?.stateSince, t0.addingTimeInterval(-30))
    }
}
