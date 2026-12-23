import XCTest
@testable import Omelette

/// Fixture trees mimic the real layouts:
///   ~/.claude/projects/<slug>/<session_id>.jsonl
///   ~/.codex/sessions/YYYY/MM/DD/rollout-<stamp>-<uuid>.jsonl
/// Both roots are injected, so nothing here can read the developer's own logs.
final class PassiveSessionScannerTests: XCTestCase {
    private var root: URL!
    private var claudeRoot: URL!
    private var codexRoot: URL!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private let alphaSlug = "-Users-tester-Projects-alpha"
    private let claudeSessionID = "37384099-5d4f-423d-ae8b-0eb0c3308aae"
    private let codexSessionID = "019fd6d6-94a9-7611-a007-3c094955e537"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PassiveScanTests-\(UUID().uuidString)", isDirectory: true)
        claudeRoot = root.appendingPathComponent("claude-projects", isDirectory: true)
        codexRoot = root.appendingPathComponent("codex-sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: codexRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixture writing

    @discardableResult
    private func write(_ contents: String, to relativePath: String, secondsAgo: TimeInterval) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try contents.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-secondsAgo)], ofItemAtPath: url.path
        )
        return url
    }

    /// A Claude transcript: preamble records first, `cwd` only on the first message
    /// record — exactly like a real one, where it lands on line 6.
    private func claudeTranscript(cwd: String, sessionID: String) -> String {
        """
        {"type":"last-prompt","leafUuid":"b118ed81-eb23-40e2-8423-f9dc1459a503","sessionId":"\(sessionID)"}
        {"type":"mode","sessionId":"\(sessionID)"}
        {"type":"user","sessionId":"\(sessionID)","cwd":"\(cwd)","uuid":"a1"}
        {"type":"assistant","sessionId":"\(sessionID)","cwd":"/somewhere/else","uuid":"a2"}

        """
    }

    /// `YYYY/MM/DD` for a date, in the same local calendar Codex names its partitions
    /// with. The scan prunes partitions that ended before the window, so a fixture's
    /// path and its mtime have to agree.
    private func codexPartition(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d/%02d/%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    private func codexRollout(cwd: String, sessionID: String) -> String {
        """
        {"timestamp":"2026-08-06T11:30:14.849Z","type":"session_meta","payload":{"session_id":"\(sessionID)","id":"\(sessionID)","cwd":"\(cwd)","originator":"Codex Desktop"}}
        {"timestamp":"2026-08-06T11:30:14.849Z","type":"event_msg","payload":{"type":"task_started"}}

        """
    }

    private func scan(recentWindow: TimeInterval = 30 * 60, workingWindow: TimeInterval = 30) -> [AgentSession] {
        PassiveSessionScanner.scan(
            claudeProjects: claudeRoot, codexSessions: codexRoot,
            now: now, recentWindow: recentWindow, workingWindow: workingWindow
        )
    }

    // MARK: - Claude

    func testAClaudeTranscriptBecomesAnApproximateSession() throws {
        try write(
            claudeTranscript(cwd: "/Users/tester/Projects/alpha", sessionID: claudeSessionID),
            to: "claude-projects/\(alphaSlug)/\(claudeSessionID).jsonl",
            secondsAgo: 300
        )

        let sessions = scan()
        XCTAssertEqual(sessions.count, 1)
        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(session.id, "claude:\(claudeSessionID)")
        XCTAssertEqual(session.sessionID, claudeSessionID, "the file name IS the session id")
        XCTAssertEqual(session.source, .claude)
        XCTAssertEqual(session.cwd, "/Users/tester/Projects/alpha", "the first record carrying cwd wins")
        XCTAssertEqual(session.projectName, "Projects / alpha")
        XCTAssertEqual(session.state, .idle)
        XCTAssertTrue(session.isApproximate)
        XCTAssertNil(session.host.pid)
        XCTAssertNil(session.activity)
        XCTAssertEqual(session.turns, 0)
        XCTAssertEqual(session.needsYouCount, 0)
        XCTAssertEqual(session.lastEventAt, now.addingTimeInterval(-300))
        XCTAssertEqual(session.stateSince, now.addingTimeInterval(-300))
    }

    func testATranscriptTouchedSecondsAgoIsWorking() throws {
        try write(
            claudeTranscript(cwd: "/Users/tester/Projects/alpha", sessionID: claudeSessionID),
            to: "claude-projects/\(alphaSlug)/\(claudeSessionID).jsonl",
            secondsAgo: 5
        )
        XCTAssertEqual(scan().first?.state, .working)
    }

    func testATranscriptOlderThanTheWindowIsNotASession() throws {
        try write(
            claudeTranscript(cwd: "/Users/tester/Projects/alpha", sessionID: claudeSessionID),
            to: "claude-projects/\(alphaSlug)/\(claudeSessionID).jsonl",
            secondsAgo: 31 * 60
        )
        XCTAssertTrue(scan().isEmpty)
    }

    func testSubagentTranscriptsAreNotSessions() throws {
        // A working machine has ~2,000 of these against ~165 real transcripts:
        // <slug>/<session_id>/subagents/agent-*.jsonl and .../workflows/*/journal.jsonl.
        // The spec ignores subagents, and "journal" is not a session at all.
        try write(
            claudeTranscript(cwd: "/Users/tester/Projects/alpha", sessionID: claudeSessionID),
            to: "claude-projects/\(alphaSlug)/\(claudeSessionID).jsonl",
            secondsAgo: 60
        )
        try write(
            claudeTranscript(cwd: "/Users/tester/Projects/alpha", sessionID: "agent-afbf299881b38acd9"),
            to: "claude-projects/\(alphaSlug)/\(claudeSessionID)/subagents/agent-afbf299881b38acd9.jsonl",
            secondsAgo: 60
        )
        try write(
            claudeTranscript(cwd: "/Users/tester/Projects/alpha", sessionID: "journal"),
            to: "claude-projects/\(alphaSlug)/\(claudeSessionID)/subagents/workflows/wf_9611ae5d/journal.jsonl",
            secondsAgo: 60
        )

        XCTAssertEqual(scan().map(\.sessionID), [claudeSessionID])
    }

    func testNonJSONLSiblingsAreIgnored() throws {
        try write("{}", to: "claude-projects/\(alphaSlug)/\(claudeSessionID).orion.json", secondsAgo: 10)
        XCTAssertTrue(scan().isEmpty)
    }

    func testATranscriptWithoutACwdFallsBackToTheProjectSlug() throws {
        try write(
            "{\"type\":\"last-prompt\",\"sessionId\":\"\(claudeSessionID)\"}\n",
            to: "claude-projects/\(alphaSlug)/\(claudeSessionID).jsonl",
            secondsAgo: 60
        )
        let session = scan().first
        XCTAssertNil(session?.cwd)
        XCTAssertEqual(session?.projectName, "Projects / alpha", "the dash slug is the fallback")
    }

    func testAnUnparseableTranscriptStillProducesASession() throws {
        // Half-written JSON is normal — a poll can land mid-write. We still know the
        // session id from the file name, which is the part the merge needs.
        try write(
            "{\"type\":\"user\",\"cwd\":\"/Users/tester/Proj",
            to: "claude-projects/\(alphaSlug)/\(claudeSessionID).jsonl",
            secondsAgo: 60
        )
        let session = scan().first
        XCTAssertEqual(session?.sessionID, claudeSessionID)
        XCTAssertNil(session?.cwd)
    }

    func testAMissingRootIsNotAnError() {
        let sessions = PassiveSessionScanner.scan(
            claudeProjects: root.appendingPathComponent("nope-claude", isDirectory: true),
            codexSessions: root.appendingPathComponent("nope-codex", isDirectory: true),
            now: now
        )
        XCTAssertTrue(sessions.isEmpty)
    }

    // MARK: - Codex

    func testACodexRolloutBecomesAnApproximateSession() throws {
        try write(
            codexRollout(cwd: "/Users/tester/Projects/beta", sessionID: codexSessionID),
            to: "codex-sessions/\(codexPartition(now))/rollout-2026-09-02T10-00-00-\(codexSessionID).jsonl",
            secondsAgo: 10
        )

        let session = try XCTUnwrap(scan().first)
        XCTAssertEqual(session.id, "codex:\(codexSessionID)")
        XCTAssertEqual(session.sessionID, codexSessionID)
        XCTAssertEqual(session.source, .codex)
        XCTAssertEqual(session.cwd, "/Users/tester/Projects/beta")
        XCTAssertEqual(session.projectName, "Projects / beta")
        XCTAssertEqual(session.state, .working)
        XCTAssertTrue(session.isApproximate)
    }

    func testANonRolloutJSONLUnderTheCodexRootIsIgnored() throws {
        try write("{}\n", to: "codex-sessions/\(codexPartition(now))/history.jsonl", secondsAgo: 10)
        XCTAssertTrue(scan().isEmpty)
    }

    func testTheThreadIDComesFromTheFileNameWhenTheHeadIsUnreadable() throws {
        try write(
            "not json at all\n",
            to: "codex-sessions/\(codexPartition(now))/rollout-2026-09-02T10-00-00-\(codexSessionID).jsonl",
            secondsAgo: 10
        )
        let session = scan().first
        XCTAssertEqual(session?.sessionID, codexSessionID)
        XCTAssertEqual(session?.projectName, "Unknown project")
    }

    func testCodexSessionIDParsing() {
        XCTAssertEqual(
            PassiveSessionScanner.codexSessionID(fileName: "rollout-2026-08-06T14-30-14-019fd6d6-94a9-7611-a007-3c094955e537"),
            "019fd6d6-94a9-7611-a007-3c094955e537"
        )
        XCTAssertNil(PassiveSessionScanner.codexSessionID(fileName: "rollout-2026-08-06T14-30-14-not-a-uuid"))
        XCTAssertNil(PassiveSessionScanner.codexSessionID(fileName: "history"))
    }

    // MARK: - Codex date-partition pruning

    func testCodexPartitionIsRecentJudgesYearsAndMonthsAndWalksEveryDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let sessionsRoot = URL(fileURLWithPath: "/Users/tester/.codex/sessions", isDirectory: true)
        let cutoff = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 2, hour: 12)))
        let firstOfTheMonth = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 1, hour: 12)))
        func isRecent(_ relativePath: String, at moment: Date? = nil) -> Bool {
            PassiveSessionScanner.codexPartitionIsRecent(
                URL(fileURLWithPath: sessionsRoot.path + "/" + relativePath, isDirectory: true),
                root: sessionsRoot, cutoff: moment ?? cutoff, calendar: calendar
            )
        }

        XCTAssertFalse(isRecent("2025"), "the year ended on 2026-01-01, long before the window")
        XCTAssertTrue(isRecent("2026"), "the year has not ended yet")
        XCTAssertFalse(isRecent("2026/07"))
        XCTAssertFalse(isRecent("2026/08"), "ended 2026-09-01; even +1 day of slack is before noon on the 2nd")
        XCTAssertTrue(isRecent("2026/08", at: firstOfTheMonth), "ended 2026-09-01, inside the day of slack")
        XCTAssertTrue(isRecent("2026/09"))

        // A day is always walked: its month has already been judged, and its files
        // are filtered by modification time. A week-old day can hold a file written a
        // minute ago.
        for day in ["2026/09/01", "2026/09/02", "2026/08/31", "2026/01/03"] {
            XCTAssertTrue(isRecent(day), day)
        }

        // Anything we cannot read as a date is walked rather than skipped.
        XCTAssertTrue(isRecent("archive"))
        XCTAssertTrue(isRecent("2026/notamonth"))
        XCTAssertTrue(isRecent("2026/09/02/extra"), "deeper than a day: walked like the day")
        XCTAssertTrue(PassiveSessionScanner.codexPartitionIsRecent(
            sessionsRoot, root: sessionsRoot, cutoff: cutoff, calendar: calendar
        ), "the root itself has no date components")
    }

    func testARolloutUnderAnOldPartitionIsNotScannedEvenWithAFreshMtime() throws {
        try write(
            codexRollout(cwd: "/Users/tester/Projects/beta", sessionID: codexSessionID),
            to: "codex-sessions/\(codexPartition(now.addingTimeInterval(-400 * 86_400)))/rollout-2025-12-11T10-00-00-\(codexSessionID).jsonl",
            secondsAgo: 10
        )
        XCTAssertTrue(scan().isEmpty, "the partition ended more than a year before the window")
    }

    /// Codex may keep a resumed thread in the rollout it started, under the day the
    /// thread began. Judged by its name, that day directory was skipped a day after it
    /// ended, and a thread resumed a week later never showed up in the scan. `now` is
    /// 2027-01-15, so a week earlier is the same month in every time zone.
    func testARolloutUnderAWeekOldDayIsScannedWhenItWasJustWritten() throws {
        try write(
            codexRollout(cwd: "/Users/tester/Projects/beta", sessionID: codexSessionID),
            to: "codex-sessions/\(codexPartition(now.addingTimeInterval(-7 * 86_400)))/rollout-2027-01-08T10-00-00-\(codexSessionID).jsonl",
            secondsAgo: 10
        )

        let session = try XCTUnwrap(scan().first)
        XCTAssertEqual(session.id, "codex:\(codexSessionID)")
        XCTAssertEqual(session.state, .working)
    }

    /// Months are still pruned: a thread resumed from an earlier month stays out of the
    /// passive scan (hooks still see it). Forty-five days before 2027-01-15 is December
    /// or late November in every time zone.
    func testARolloutFromAnEarlierMonthIsStillPruned() throws {
        try write(
            codexRollout(cwd: "/Users/tester/Projects/beta", sessionID: codexSessionID),
            to: "codex-sessions/\(codexPartition(now.addingTimeInterval(-45 * 86_400)))/rollout-2026-12-01T10-00-00-\(codexSessionID).jsonl",
            secondsAgo: 10
        )
        XCTAssertTrue(scan().isEmpty)
    }

    // MARK: - Both roots at once

    func testBothProvidersAreScannedInOnePass() throws {
        try write(
            claudeTranscript(cwd: "/Users/tester/Projects/alpha", sessionID: claudeSessionID),
            to: "claude-projects/\(alphaSlug)/\(claudeSessionID).jsonl",
            secondsAgo: 600
        )
        try write(
            codexRollout(cwd: "/Users/tester/Projects/beta", sessionID: codexSessionID),
            to: "codex-sessions/\(codexPartition(now))/rollout-2026-09-02T10-00-00-\(codexSessionID).jsonl",
            secondsAgo: 5
        )

        let sessions = scan()
        XCTAssertEqual(Set(sessions.map(\.id)), ["claude:\(claudeSessionID)", "codex:\(codexSessionID)"])
        XCTAssertEqual(sessions.first(where: { $0.source == .claude })?.state, .idle)
        XCTAssertEqual(sessions.first(where: { $0.source == .codex })?.state, .working)
    }

    // MARK: - Omelette's renewal start (spec 2026-10-25 § Package 2)

    func testOmelettesRenewalStartIsNotASession() throws {
        let renewalID = "5b0f3a52-8c1d-4e6f-9a7b-1c2d3e4f5a6b"
        try write(
            claudeTranscript(cwd: "/Users/tester/Library/Application Support/UsageTracker/ClaudeRenewal", sessionID: renewalID),
            to: "claude-projects/-Users-tester-Library-Application-Support-UsageTracker-ClaudeRenewal/\(renewalID).jsonl",
            secondsAgo: 5
        )
        try write(
            claudeTranscript(cwd: "/Users/tester/Projects/alpha", sessionID: claudeSessionID),
            to: "claude-projects/\(alphaSlug)/\(claudeSessionID).jsonl",
            secondsAgo: 300
        )

        let sessions = PassiveSessionScanner.scan(
            claudeProjects: claudeRoot, codexSessions: codexRoot, now: now, ignoringClaudeSessions: [renewalID]
        )
        XCTAssertEqual(sessions.map(\.sessionID), [claudeSessionID])
    }

    func testTheRenewalIDIsMatchedWhateverItsCase() throws {
        let renewalID = "5b0f3a52-8c1d-4e6f-9a7b-1c2d3e4f5a6b"
        try write(
            claudeTranscript(cwd: "/Users/tester/Library/Application Support/UsageTracker/ClaudeRenewal", sessionID: renewalID),
            to: "claude-projects/-Users-tester-Library-Application-Support-UsageTracker-ClaudeRenewal/\(renewalID).jsonl",
            secondsAgo: 5
        )
        let sessions = PassiveSessionScanner.scan(
            claudeProjects: claudeRoot, codexSessions: codexRoot, now: now, ignoringClaudeSessions: [renewalID.uppercased()]
        )
        XCTAssertTrue(sessions.isEmpty)
    }

    // MARK: - A row's terminal, from Claude Code's list of its processes (spec 2026-12-23 § P1, A5)

    /// Two hours before `now`, as Claude Code writes it and as the kernel keeps it.
    private static let procStart = "Fri Jan 15 06:00:00 2027"
    private static let processStarted = Date(timeIntervalSince1970: 1_799_992_800.482_913)
    private static let iterm = HostWalk.Terminal(pid: 501, bundleID: "com.googlecode.iterm2", tty: "/dev/ttys004")

    private func writeClaudeProcess(_ pid: Int, sessionID: String) throws {
        try write(
            #"{"pid":\#(pid),"sessionId":"\#(sessionID)","cwd":"/work/alpha","procStart":"\#(Self.procStart)","status":"idle"}"#,
            to: "claude-sessions/\(pid).json", secondsAgo: 60
        )
    }

    private func writeClaudeTranscript() throws {
        try write(
            claudeTranscript(cwd: "/work/alpha", sessionID: claudeSessionID),
            to: "claude-projects/-work-alpha/\(claudeSessionID).jsonl", secondsAgo: 300
        )
    }

    /// `starts` is the kernel's answer for the live processes, `terminals` the parent walk's; a
    /// walk from any other pid fails the test.
    private func scanWithProcesses(
        starts: [pid_t: Date], terminals: [pid_t: HostWalk.Terminal] = [:]
    ) -> [AgentSession] {
        PassiveSessionScanner.scan(
            claudeProjects: claudeRoot, codexSessions: codexRoot, now: now,
            claudeSessions: root.appendingPathComponent("claude-sessions", isDirectory: true),
            processStart: { starts[$0] },
            terminal: { pid in
                guard let terminal = terminals[pid] else {
                    XCTFail("walked from \(pid)")
                    return HostWalk.Terminal()
                }
                return terminal
            }
        )
    }

    func testAClaudeRowGetsTheTerminalOfItsRunningProcess() throws {
        try writeClaudeTranscript()
        try writeClaudeProcess(18923, sessionID: claudeSessionID)

        let session = try XCTUnwrap(
            scanWithProcesses(starts: [18923: Self.processStarted], terminals: [18923: Self.iterm]).first
        )
        XCTAssertEqual(
            session.host, AgentHostInfo(pid: 501, bundleID: "com.googlecode.iterm2", tty: "/dev/ttys004"),
            "the terminal app's pid, as in a hook's row"
        )
        XCTAssertTrue(session.isApproximate, "what the agent is doing is still a guess")
        XCTAssertEqual(session.state, .idle)
    }

    func testAClaudeRowWithoutItsProcessHasNoHost() throws {
        try writeClaudeTranscript()
        XCTAssertEqual(scanWithProcesses(starts: [:]).map(\.host), [.none], "no folder")

        try writeClaudeProcess(18923, sessionID: claudeSessionID)
        XCTAssertEqual(scanWithProcesses(starts: [:]).map(\.host), [.none], "the process has gone")
        XCTAssertEqual(
            scanWithProcesses(starts: [18923: Self.processStarted.addingTimeInterval(60)]).map(\.host), [.none],
            "another program has its number"
        )

        try writeClaudeProcess(18923, sessionID: "5b0f3a52-8c1d-4e6f-9a7b-1c2d3e4f5a6b")
        XCTAssertEqual(
            scanWithProcesses(starts: [18923: Self.processStarted]).map(\.host), [.none], "another session's process"
        )
    }

    func testWithoutAFolderOfProcessesNothingOnTheMachineIsAsked() throws {
        try writeClaudeTranscript()
        try writeClaudeProcess(18923, sessionID: claudeSessionID)

        let sessions = PassiveSessionScanner.scan(
            claudeProjects: claudeRoot, codexSessions: codexRoot, now: now,
            processStart: { pid in
                XCTFail("asked when \(pid) started")
                return nil
            },
            terminal: { pid in
                XCTFail("walked from \(pid)")
                return HostWalk.Terminal()
            }
        )
        XCTAssertEqual(sessions.map(\.host), [.none])
    }

    func testACodexRowGetsNoHost() throws {
        try write(
            codexRollout(cwd: "/work/beta", sessionID: codexSessionID),
            to: "codex-sessions/\(codexPartition(now))/rollout-2026-09-02T10-00-00-\(codexSessionID).jsonl",
            secondsAgo: 5
        )
        try writeClaudeProcess(18923, sessionID: codexSessionID)

        let sessions = scanWithProcesses(starts: [18923: Self.processStarted])
        XCTAssertEqual(sessions.map(\.source), [.codex])
        XCTAssertEqual(sessions.map(\.host), [.none])
    }
}
