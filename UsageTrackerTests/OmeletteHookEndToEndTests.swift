import XCTest
@testable import Omelette

/// Spawns the built `omelette-hook`. The test host is `$(BUILT_PRODUCTS_DIR)/Omelette.app`,
/// so `AgentPaths.bundledHelperURL` (`Bundle.main/Contents/Helpers/omelette-hook`) is the
/// binary the Embed Dependencies phase just copied and signed — no environment lookup needed.
final class OmeletteHookEndToEndTests: XCTestCase {
    private final class Box: @unchecked Sendable { var events: [AgentEvent] = []; var replies: [AgentReply] = [] }

    private var socketURL: URL!
    private var server: AgentEventServer?
    private let box = Box()

    override func setUp() {
        socketURL = AgentFixture.temporarySocketURL()
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: AgentPaths.bundledHelperURL.path),
            "omelette-hook missing at \(AgentPaths.bundledHelperURL.path) — check the OmeletteHook target and the embed dependency in project.yml"
        )
    }

    override func tearDown() {
        server?.stop()
        server = nil
        try? FileManager.default.removeItem(at: socketURL)
    }

    private func startServer() throws {
        let box = self.box
        let server = AgentEventServer(socketURL: socketURL) { event, reply in box.events.append(event); box.replies.append(reply) }
        try server.start()
        self.server = server
    }

    private struct Run {
        /// 0: the helper left by itself. 75: a watchdog ended it, a minute after the start, or for
        /// a held request five seconds after its decision timeout. So no assertion here needs a
        /// clock to tell the two apart.
        let status: Int32
        let stdout: Data
        let elapsed: TimeInterval
    }

    private struct Launched {
        let process: Process
        let stdin: Pipe
        let stdout: Pipe
        let started: Date
    }

    static let allowJSON = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"# + "\n"
    static let denyJSON = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny"}}}"# + "\n"

    /// Starts the helper against the temp socket with `input` on stdin (or only `arguments`).
    /// `decisionTimeout` sets OMELETTE_DECISION_TIMEOUT (seconds) — the helper honours it
    /// only because the socket override is in the temp dir. `cmux` sets the three
    /// CMUX_* variables a cmux shell exports; they are always cleared first, so a
    /// tester who happens to run the suite inside cmux still gets a clean control case.
    /// `budgetMilliseconds` sets OMELETTE_HOOK_BUDGET_MS and `connectTimeout`
    /// OMELETTE_CONNECT_TIMEOUT (seconds); nil leaves the shipped 800 ms and 0.3 s. The
    /// defaults are far above what a loaded machine needs.
    /// `keepsStdinOpen` leaves the helper waiting for the end of its input: see `finishHeld`.
    private func launchHelper(
        stdin input: String? = nil,
        arguments: [String] = [],
        decisionTimeout: TimeInterval? = nil,
        cmux: [String: String] = [:],
        extraEnvironment: [String: String] = [:],
        budgetMilliseconds: Int? = 60_000,
        connectTimeout: TimeInterval? = 10,
        keepsStdinOpen: Bool = false
    ) throws -> Launched {
        let process = Process()
        process.executableURL = AgentPaths.bundledHelperURL
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment[AgentPaths.socketEnvironmentKey] = socketURL.path
        if let decisionTimeout { environment[AgentPaths.decisionTimeoutEnvironmentKey] = String(decisionTimeout) }
        if let budgetMilliseconds { environment[AgentPaths.hookBudgetEnvironmentKey] = String(budgetMilliseconds) }
        if let connectTimeout { environment[AgentPaths.connectTimeoutEnvironmentKey] = String(connectTimeout) }
        for key in ["CMUX_WORKSPACE_ID", "CMUX_SURFACE_ID", "CMUX_SOCKET_PATH"] {
            environment.removeValue(forKey: key)
        }
        for (key, value) in cmux { environment[key] = value }
        // The renewal mark is cleared first, like the cmux variables: the control case must
        // not depend on the shell the suite runs in.
        environment.removeValue(forKey: ClaudeRenewalMarker.environmentKey)
        for (key, value) in extraEnvironment { environment[key] = value }
        process.environment = environment
        let stdout = Pipe()
        let stdin = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        process.standardInput = stdin
        let started = Date()
        try process.run()
        if let input { stdin.fileHandleForWriting.write(Data(input.utf8)) }
        if !keepsStdinOpen { try stdin.fileHandleForWriting.close() }
        return Launched(process: process, stdin: stdin, stdout: stdout, started: started)
    }

    /// Drains stdout (the helper writes at most one short line, so the pipe never
    /// fills) and waits for exit.
    private func finish(_ launched: Launched) -> Run {
        let output = launched.stdout.fileHandleForReading.readDataToEndOfFile()
        launched.process.waitUntilExit()
        return Run(status: launched.process.terminationStatus, stdout: output, elapsed: Date().timeIntervalSince(launched.started))
    }

    /// Fire-and-forget events: launch and finish in one go.
    private func runHelper(
        stdin input: String? = nil,
        arguments: [String] = [],
        decisionTimeout: TimeInterval? = nil,
        cmux: [String: String] = [:],
        extraEnvironment: [String: String] = [:]
    ) throws -> Run {
        finish(try launchHelper(
            stdin: input, arguments: arguments, decisionTimeout: decisionTimeout, cmux: cmux,
            extraEnvironment: extraEnvironment
        ))
    }

    /// The reply handle of the `count`-th event, once the server has delivered it on main.
    private func waitForReply(_ count: Int = 1, timeout: TimeInterval = 2) -> AgentReply? {
        guard waitForEvents(count, timeout: timeout) else { return nil }
        return box.replies[count - 1]
    }

    /// Events arrive on the main queue, which only runs while the test lets it.
    private func waitForEvents(_ count: Int, timeout: TimeInterval = 2) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while box.events.count < count && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return box.events.count >= count
    }

    func testClaudeStdinPayloadReachesTheServer() throws {
        try startServer()

        let run = try runHelper(stdin: AgentFixture.preToolUseBash)

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.isEmpty, "the helper must never write to stdout")
        XCTAssertTrue(waitForEvents(1))
        let event = try XCTUnwrap(box.events.first)
        XCTAssertEqual(event.source, .claude)
        XCTAssertEqual(event.kind, .toolStarted)
        XCTAssertEqual(event.sessionID, "sess-1")
        XCTAssertEqual(event.cwd, "/Users/me/Desktop/Usage tracker")
        XCTAssertEqual(event.toolSummary, "Regenerate the project")
        XCTAssertFalse(event.isSubagent)
        XCTAssertLessThan(abs(event.receivedAt.timeIntervalSinceNow), 5, "received_at must be the helper's wall clock")
        XCTAssertEqual(server?.receivedCount, 1)
        XCTAssertEqual(server?.droppedCount, 0)
    }

    func testCodexArgvPayloadReachesTheServer() throws {
        try startServer()

        let run = try runHelper(arguments: ["--codex", AgentFixture.codexTurnComplete])

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.isEmpty)
        XCTAssertTrue(waitForEvents(1))
        XCTAssertEqual(box.events.first?.source, .codex)
        XCTAssertEqual(box.events.first?.kind, .codexTurnComplete)
        XCTAssertEqual(box.events.first?.sessionID, "thr-9")
        XCTAssertEqual(box.events.first?.cwd, "/Users/me/Desktop/Orion Gate")
    }

    func testEveryClaudeEventRoundTrips() throws {
        try startServer()
        let cases: [(payload: String, kind: AgentEvent.Kind)] = [
            (AgentFixture.sessionStart, .sessionStart),
            (AgentFixture.userPromptSubmit, .promptSubmitted),
            (AgentFixture.preToolUseBash, .toolStarted),
            (AgentFixture.postToolUseBash, .toolFinished),
            (AgentFixture.permissionRequestEdit, .permissionRequested),
            (AgentFixture.notificationPermission, .notificationPermission),
            (AgentFixture.notificationIdle, .notificationIdle),
            (AgentFixture.stop, .stop),
            (AgentFixture.sessionEnd, .sessionEnd),
            (AgentFixture.subagentPreToolUse, .toolStarted),
        ]

        // One event at a time, as Claude Code runs its hooks: the server decodes each
        // connection on its own queue, so a helper that has exited may not be decoded yet
        // when the next one connects.
        for (index, entry) in cases.enumerated() {
            XCTAssertEqual(try runHelper(stdin: entry.payload, decisionTimeout: 0.2).status, 0)
            XCTAssertTrue(waitForEvents(index + 1), "event \(index + 1) arrived")
        }
        XCTAssertEqual(box.events.map(\.kind), cases.map(\.kind))
        XCTAssertEqual(box.events.last?.isSubagent, true)
    }

    // MARK: - PermissionRequest decisions (spec rules 1, 3, 5)

    func testAllowIsPrintedExactlyAsClaudeExpectsIt() throws {
        try startServer()
        let launched = try launchHelper(stdin: AgentFixture.permissionRequestEdit)

        let reply = try XCTUnwrap(waitForReply())
        XCTAssertEqual(box.events.first?.kind, .permissionRequested)
        XCTAssertEqual(box.events.first?.toolSummary, "Edit WalletView.swift")
        XCTAssertEqual(reply.requestID?.count, 32)
        XCTAssertEqual(box.events.first?.requestID, reply.requestID)
        XCTAssertFalse(reply.isSettled)
        reply.send(.allow)

        let run = finish(launched)
        XCTAssertEqual(run.status, 0)
        XCTAssertEqual(String(decoding: run.stdout, as: UTF8.self), Self.allowJSON)
        XCTAssertLessThan(run.elapsed, 10)
    }

    func testDenyIsPrintedExactlyAsClaudeExpectsIt() throws {
        try startServer()
        let launched = try launchHelper(stdin: AgentFixture.permissionRequestEdit)
        let reply = try XCTUnwrap(waitForReply())
        reply.send(.deny)

        let run = finish(launched)
        XCTAssertEqual(run.status, 0)
        XCTAssertEqual(String(decoding: run.stdout, as: UTF8.self), Self.denyJSON)
    }

    func testNoDecisionPrintsNothingAndTheHelperGivesUpByItself() throws {
        try startServer()
        let launched = try launchHelper(stdin: AgentFixture.permissionRequestEdit, decisionTimeout: 0.5)
        let reply = try XCTUnwrap(waitForReply())
        // The app says nothing: the helper must give up on its own.
        let run = finish(launched)

        XCTAssertEqual(run.status, 0, "its own timeout ended the wait, not the watchdog behind it")
        XCTAssertTrue(run.stdout.isEmpty, "no decision → no output: \(String(decoding: run.stdout, as: UTF8.self))")
        XCTAssertGreaterThanOrEqual(run.elapsed, 0.45, "and not before the time it was given")
        XCTAssertTrue(waitOnMainUntil { reply.isSettled }, "the server saw the helper leave")
    }

    func testNullDecisionFromTheAppPrintsNothing() throws {
        try startServer()
        let launched = try launchHelper(stdin: AgentFixture.permissionRequestEdit)
        let reply = try XCTUnwrap(waitForReply())
        reply.send(nil)   // presence release / expiry

        let run = finish(launched)
        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.isEmpty)
        XCTAssertLessThan(run.elapsed, 10)
    }

    func testAReplyWithAnotherRequestIDPrintsNothing() throws {
        try startServer()
        let launched = try launchHelper(stdin: AgentFixture.permissionRequestEdit, decisionTimeout: 1)
        let reply = try XCTUnwrap(waitForReply())
        XCTAssertNotEqual(reply.requestID, AgentFixture.requestID)
        reply.sendRaw(AgentReply.line(requestID: AgentFixture.requestID, decision: .allow))   // forged: someone else's id

        let run = finish(launched)
        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.isEmpty, "an allow for a foreign id must never reach Claude")
    }

    func testMalformedRepliesPrintNothing() throws {
        try startServer()
        let forged: [Data] = [
            Data("not json\n".utf8),
            Data("{\"v\":2,\"decision\":\"allow\"}\n".utf8),                         // no request_id
            Data("{\"v\":2,\"request_id\":\"".utf8) + Data("X".utf8) + Data("\",\"decision\":\"allow\"}\n".utf8),
            Data("[\"allow\"]\n".utf8),
        ]
        for line in forged {
            let launched = try launchHelper(stdin: AgentFixture.permissionRequestEdit, decisionTimeout: 1)
            let reply = try XCTUnwrap(waitForReply(box.events.count + 1))
            reply.sendRaw(line)
            let run = finish(launched)
            XCTAssertEqual(run.status, 0)
            XCTAssertTrue(run.stdout.isEmpty, "printed for \(String(decoding: line, as: UTF8.self))")
        }
    }

    func testADecisionOtherThanAllowOrDenyPrintsNothing() throws {
        try startServer()
        let launched = try launchHelper(stdin: AgentFixture.permissionRequestEdit, decisionTimeout: 1)
        let reply = try XCTUnwrap(waitForReply())
        let id = try XCTUnwrap(reply.requestID)
        reply.sendRaw(Data("{\"v\":2,\"request_id\":\"\(id)\",\"decision\":\"maybe\"}\n".utf8))

        let run = finish(launched)
        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.isEmpty)
    }

    func testEachPermissionRequestGetsAFreshID() throws {
        try startServer()
        let first = try launchHelper(stdin: AgentFixture.permissionRequestEdit)
        let firstReply = try XCTUnwrap(waitForReply(1))
        let second = try launchHelper(stdin: AgentFixture.permissionRequestEdit)
        let secondReply = try XCTUnwrap(waitForReply(2))
        XCTAssertNotEqual(firstReply.requestID, secondReply.requestID)
        firstReply.send(nil)
        secondReply.send(nil)
        _ = finish(first)
        _ = finish(second)
    }

    func testOtherEventsStillNeverWaitAndNeverPrint() throws {
        try startServer()
        let run = try runHelper(stdin: AgentFixture.preToolUseBash)
        XCTAssertEqual(run.status, 0, "it left by itself")
        XCTAssertTrue(run.stdout.isEmpty)
        XCTAssertTrue(waitForEvents(1))
        XCTAssertNil(box.events.first?.requestID, "only a PermissionRequest carries an id")
    }

    func testTheTimeoutOverrideCannotLengthenTheWait() throws {
        // OMELETTE_DECISION_TIMEOUT is clamped to the production 140 s; a huge value
        // must not turn into a longer hold. Observable here only as "still exits when
        // the app answers", so the assertion is on the answer path, not on 140 s.
        try startServer()
        let launched = try launchHelper(stdin: AgentFixture.permissionRequestEdit, decisionTimeout: 1_000_000)
        let reply = try XCTUnwrap(waitForReply())
        reply.send(.allow)
        let run = finish(launched)
        XCTAssertEqual(String(decoding: run.stdout, as: UTF8.self), Self.allowJSON)
    }

    private func waitOnMainUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    func testWithoutAServerTheHelperExitsByItself() throws {
        // Nothing listens at socketURL — the normal case when Omelette is not running.
        let run = try runHelper(stdin: AgentFixture.stop)

        XCTAssertEqual(run.status, 0, "it left by itself")
        XCTAssertTrue(run.stdout.isEmpty)
    }

    func testGarbageAndEmptyInputExitZeroWithoutEvents() throws {
        try startServer()

        XCTAssertEqual(try runHelper(stdin: "not json").status, 0)
        XCTAssertEqual(try runHelper(stdin: "").status, 0)
        XCTAssertEqual(try runHelper(stdin: "[1,2,3]").status, 0)
        XCTAssertEqual(try runHelper(arguments: ["--codex"]).status, 0)
        XCTAssertEqual(try runHelper(arguments: ["--codex", "{bad"]).status, 0)

        XCTAssertFalse(waitForEvents(1, timeout: 0.3))
        XCTAssertEqual(server?.receivedCount, 0)
        XCTAssertEqual(server?.droppedCount, 0, "the helper sends nothing it could not parse")
    }

    func testOversizedToolInputIsShrunkNotLost() throws {
        try startServer()
        let content = String(repeating: "z", count: 100 * 1024)
        let payload = AgentFixture.claude(
            "PreToolUse",
            extra: #""tool_name":"Write","tool_input":{"file_path":"/tmp/big.txt","content":"\#(content)"}"#
        )

        XCTAssertEqual(try runHelper(stdin: payload).status, 0)

        XCTAssertTrue(waitForEvents(1))
        XCTAssertEqual(box.events.first?.kind, .toolStarted)
        XCTAssertEqual(box.events.first?.toolSummary, "Write big.txt")
        XCTAssertEqual(server?.droppedCount, 0)
    }

    /// A shrunk payload's detail ends with the app's truncation notice, so the row
    /// says the text is a prefix. The caps below are about what the helper sent:
    /// assert the notice once, then measure the text under it.
    private func detailWithoutNotice(_ detail: String?, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let detail = try XCTUnwrap(detail, file: file, line: line)
        let suffix = "\n" + AgentToolSummary.truncationNotice
        XCTAssertTrue(detail.hasSuffix(suffix), "a shrunk payload must say so", file: file, line: line)
        return String(detail.dropLast(suffix.count))
    }

    func testAnOversizedBashKeepsItsDescriptionAndFourKilobytesOfCommand() throws {
        try startServer()
        let command = String(repeating: "echo hello; ", count: 10_000)   // ~120 KB
        let payload = AgentFixture.claude(
            "PreToolUse",
            extra: #""tool_name":"Bash","tool_input":{"command":"\#(command)","description":"Warm the cache"}"#
        )

        XCTAssertEqual(try runHelper(stdin: payload).status, 0)

        XCTAssertTrue(waitForEvents(1))
        let event = try XCTUnwrap(box.events.first)
        XCTAssertEqual(event.toolSummary, "Warm the cache", "the description must survive the shrink")
        let command4096 = try detailWithoutNotice(event.toolDetail)
        XCTAssertEqual(command4096.count, 4096, "4096 kept by the helper, under the app's own 4096 cap")
        XCTAssertTrue(command4096.hasPrefix("echo hello; "))
        XCTAssertEqual(server?.droppedCount, 0)
    }

    func testAnOversizedQuestionKeepsItsQuestionsAndOptions() throws {
        try startServer()
        let padding = String(repeating: "p", count: 100 * 1024)
        let payload = AgentFixture.claude(
            "PreToolUse",
            extra: #""tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Tabs or spaces?","header":"Style","multiSelect":false,"options":[{"label":"Tabs","description":"\#(padding)"},{"label":"Spaces","description":"four"}]}]}"#
        )

        XCTAssertEqual(try runHelper(stdin: payload).status, 0)

        XCTAssertTrue(waitForEvents(1))
        let event = try XCTUnwrap(box.events.first)
        XCTAssertEqual(event.toolSummary, "Question: Tabs or spaces?")
        XCTAssertEqual(try detailWithoutNotice(event.toolDetail), "Tabs or spaces?\n• Tabs\n• Spaces")
        XCTAssertEqual(event.attention, .question(count: 1, multiSelect: false))
        XCTAssertEqual(server?.droppedCount, 0)
    }

    func testAnOversizedPlanKeepsItsFirstKilobyte() throws {
        try startServer()
        let plan = "# Rework the ring\n\n" + String(repeating: "step. ", count: 20_000)   // ~120 KB
        let payload = AgentFixture.claude(
            "PreToolUse",
            extra: #""tool_name":"ExitPlanMode","tool_input":{"plan":"\#(plan.replacingOccurrences(of: "\n", with: "\\n"))"}"#
        )

        XCTAssertEqual(try runHelper(stdin: payload).status, 0)

        XCTAssertTrue(waitForEvents(1))
        let event = try XCTUnwrap(box.events.first)
        XCTAssertEqual(event.toolSummary, "Plan ready for review: Rework the ring")
        XCTAssertEqual(event.attention, .plan)
        let plan1024 = try detailWithoutNotice(event.toolDetail)
        XCTAssertEqual(plan1024.count, 1024, "the helper keeps a kilobyte of plan")
        XCTAssertTrue(plan1024.hasPrefix("# Rework the ring"))
        XCTAssertEqual(server?.droppedCount, 0)
    }

    func testHostInfoIsWellFormed() throws {
        // Under xcodebuild no known terminal sits above the test host, so the fields may be nil;
        // when present, a pid is a live process with a bundle id and a tty is a /dev path.
        try startServer()

        XCTAssertEqual(try runHelper(stdin: AgentFixture.stop).status, 0)

        XCTAssertTrue(waitForEvents(1))
        let host = try XCTUnwrap(box.events.first?.host)
        if let pid = host.pid {
            XCTAssertEqual(kill(pid, 0), 0, "host pid \(pid) is not alive")
            XCTAssertNotNil(host.bundleID)
        }
        if let tty = host.tty { XCTAssertTrue(tty.hasPrefix("/dev/tty"), tty) }
    }

    func testACmuxShellsEnvironmentReachesTheAppAsHostIDs() throws {
        // cmux exports these into the shell it runs `claude` in; the helper is a child
        // of that shell, so its own environment is where they come from.
        try startServer()

        let run = try runHelper(stdin: AgentFixture.stop, cmux: [
            "CMUX_WORKSPACE_ID": "ws-7",
            "CMUX_SURFACE_ID": "sf-3",
            "CMUX_SOCKET_PATH": "/tmp/cmux-test.sock",
        ])

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(waitForEvents(1))
        let host = try XCTUnwrap(box.events.first?.host)
        XCTAssertEqual(host.cmuxWorkspace, "ws-7")
        XCTAssertEqual(host.cmuxSurface, "sf-3")
        XCTAssertEqual(host.cmuxSocket, "/tmp/cmux-test.sock")
    }

    func testWithoutCmuxInTheEnvironmentTheIDsAreAbsent() throws {
        try startServer()

        XCTAssertEqual(try runHelper(stdin: AgentFixture.stop).status, 0)

        XCTAssertTrue(waitForEvents(1))
        let host = try XCTUnwrap(box.events.first?.host)
        XCTAssertNil(host.cmuxWorkspace)
        XCTAssertNil(host.cmuxSurface)
        XCTAssertNil(host.cmuxSocket)
    }

    // MARK: - The watchdog, seen from outside (spec 2026-12-23 backlog closure § P1, hook seams)

    /// For a helper started with `keepsStdinOpen` and no input: it waits for the end of its stdin,
    /// so only its watchdog can end it. One that outlives `limit` is let go by closing the pipe:
    /// it then reads an empty payload, sends nothing, and the test has already failed.
    private func finishHeld(
        _ launched: Launched, within limit: TimeInterval = 30,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> Run {
        XCTAssertTrue(
            waitOnMainUntil(timeout: limit) { !launched.process.isRunning },
            "the watchdog ends a helper that is held", file: file, line: line
        )
        try launched.stdin.fileHandleForWriting.close()
        return finish(launched)
    }

    func testAHelperHeldPastItsBudgetIsEndedByItsWatchdogWhichSaysSo() throws {
        let run = try finishHeld(launchHelper(budgetMilliseconds: 200, keepsStdinOpen: true))

        XCTAssertEqual(run.status, 75, "under a test's socket the watchdog says it was the one")
        XCTAssertTrue(run.stdout.isEmpty)
    }

    /// No socket override, and one outside the allowed folders: the budget is ignored, so the
    /// 800 ms watchdog ends the helper, and it still exits 0. Nothing is written to the helper, so
    /// nothing can reach the app's real socket.
    func testTheBudgetIsIgnoredWithoutAnHonouredSocketOverride() throws {
        for socket in ["", "/nonexistent/om.sock"] {
            let run = try finishHeld(launchHelper(
                extraEnvironment: [AgentPaths.socketEnvironmentKey: socket],
                budgetMilliseconds: 60_000, keepsStdinOpen: true
            ))

            XCTAssertEqual(run.status, 0, "socket override: \"\(socket)\"")
            XCTAssertTrue(run.stdout.isEmpty)
        }
    }

    /// A listener at `socketURL` that never accepts. A connection lands in its backlog, and a line
    /// longer than the socket's 8 KB buffer is never written whole: the helper stays in its write
    /// until the connect deadline, which covers the write, or its watchdog.
    private func listenWithoutAccepting() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0, "socket() failed: \(errno)")
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        withUnsafeMutablePointer(to: &address.sun_path) { tuple in
            tuple.withMemoryRebound(to: CChar.self, capacity: capacity) { buffer in
                _ = socketURL.path.withCString { strlcpy(buffer, $0, capacity) }
            }
        }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bound, 0, "bind() failed: \(errno)")
        XCTAssertEqual(listen(fd, 8), 0, "listen() failed: \(errno)")
        return fd
    }

    /// About 40 KB: more than the socket's buffer, less than the 64 KB past which it is shrunk.
    private static let unreadableStop = AgentFixture.claude(
        "Stop", extra: #""last_assistant_message":"\#(String(repeating: "x", count: 40 * 1024))""#
    )

    /// With the shipped 0.3 s the helper would give up on the write and exit 0. An infinite value
    /// is capped: the helper would crash turning that deadline into milliseconds.
    func testTheConnectTimeoutOverrideHoldsTheWriteUntilTheBudgetEnds() throws {
        let listener = try listenWithoutAccepting()
        defer { close(listener) }
        for timeout in [60, TimeInterval.infinity] {
            let run = finish(try launchHelper(
                stdin: Self.unreadableStop, budgetMilliseconds: 2_000, connectTimeout: timeout
            ))

            XCTAssertEqual(run.status, 75, "still writing when its budget ended, timeout \(timeout)")
            XCTAssertTrue(run.stdout.isEmpty)
        }
    }

    func testTheShippedConnectDeadlineEndsAWriteNobodyReads() throws {
        let listener = try listenWithoutAccepting()
        defer { close(listener) }
        let run = finish(try launchHelper(
            stdin: Self.unreadableStop, budgetMilliseconds: 60_000, connectTimeout: nil
        ))

        XCTAssertEqual(run.status, 0, "it gave up by itself, long before its watchdog")
        XCTAssertTrue(run.stdout.isEmpty)
    }

    // MARK: - Codex hooks

    func testCodexHookStdinPayloadReachesTheServer() throws {
        try startServer()

        let run = try runHelper(stdin: AgentFixture.codexHookPreToolUseBash, arguments: ["--codex-hook"])

        XCTAssertEqual(run.status, 0, "it left by itself")
        XCTAssertTrue(run.stdout.isEmpty, "a PreToolUse must never print")
        XCTAssertTrue(waitForEvents(1))
        let event = try XCTUnwrap(box.events.first)
        XCTAssertEqual(event.source, .codex)
        XCTAssertEqual(event.kind, .toolStarted)
        XCTAssertEqual(event.sessionID, AgentFixture.codexSessionUUID)
        XCTAssertEqual(event.cwd, "/Users/me/Desktop/Orion Gate")
        XCTAssertEqual(event.toolName, "Bash")
        XCTAssertNil(event.requestID)
    }

    func testEveryCodexHookEventRoundTrips() throws {
        try startServer()
        let cases: [(payload: String, kind: AgentEvent.Kind)] = [
            (AgentFixture.codexHookSessionStart, .sessionStart),
            (AgentFixture.codexHookPreToolUseBash, .toolStarted),
            (AgentFixture.codexHookStop, .stop),
        ]

        // One event at a time, for the reason `testEveryClaudeEventRoundTrips` gives.
        for (index, entry) in cases.enumerated() {
            XCTAssertEqual(try runHelper(stdin: entry.payload, arguments: ["--codex-hook"]).status, 0)
            XCTAssertTrue(waitForEvents(index + 1), "event \(index + 1) arrived")
        }
        XCTAssertEqual(box.events.map(\.kind), cases.map(\.kind))
        XCTAssertEqual(Set(box.events.map(\.source)), [.codex])
    }

    func testACodexHookPermissionRequestIsHeldAndAnswered() throws {
        try startServer()
        let launched = try launchHelper(
            stdin: AgentFixture.codexHookPermissionRequestApplyPatch, arguments: ["--codex-hook"]
        )

        let reply = try XCTUnwrap(waitForReply())
        XCTAssertEqual(box.events.first?.source, .codex)
        XCTAssertEqual(box.events.first?.kind, .permissionRequested)
        XCTAssertEqual(box.events.first?.toolName, "apply_patch")
        XCTAssertEqual(reply.requestID?.count, 32)
        XCTAssertEqual(box.events.first?.requestID, reply.requestID)
        reply.send(.allow)

        let run = finish(launched)
        XCTAssertEqual(run.status, 0)
        XCTAssertEqual(
            String(decoding: run.stdout, as: UTF8.self), Self.allowJSON,
            "Codex reads the same hookSpecificOutput line Claude Code does"
        )
    }

    func testTheCodexNotifyTransportStillGetsNoRequestID() throws {
        try startServer()

        let run = try runHelper(arguments: ["--codex", AgentFixture.codexTurnComplete])

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(waitForEvents(1))
        XCTAssertEqual(box.events.first?.kind, .codexTurnComplete)
        XCTAssertNil(box.events.first?.requestID, "notify is one-shot; there is nothing to hold")
    }

    func testCodexHookWithGarbageOnStdinExitsZeroWithoutAnEvent() throws {
        try startServer()

        XCTAssertEqual(try runHelper(stdin: "not json", arguments: ["--codex-hook"]).status, 0)
        XCTAssertEqual(try runHelper(stdin: "", arguments: ["--codex-hook"]).status, 0)

        XCTAssertFalse(waitForEvents(1, timeout: 0.3))
        XCTAssertEqual(server?.droppedCount, 0)
    }

    // MARK: - Omelette's renewal start (spec 2026-10-25 § Package 2)

    func testTheRenewalStartReportsNothing() throws {
        try startServer()

        let run = try runHelper(
            stdin: AgentFixture.sessionStart,
            extraEnvironment: [ClaudeRenewalMarker.environmentKey: ClaudeRenewalMarker.value]
        )

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(run.stdout.isEmpty)
        XCTAssertFalse(waitForEvents(1, timeout: 0.5), "Omelette's own start of Claude Code is not an agent session")
        XCTAssertEqual(server?.receivedCount, 0)
    }

    func testAnyOtherValueOfTheMarkIsAnOrdinarySession() throws {
        try startServer()

        let run = try runHelper(stdin: AgentFixture.sessionStart, extraEnvironment: [ClaudeRenewalMarker.environmentKey: "0"])

        XCTAssertEqual(run.status, 0)
        XCTAssertTrue(waitForEvents(1))
        XCTAssertEqual(box.events.first?.sessionID, "sess-1")
    }
}
