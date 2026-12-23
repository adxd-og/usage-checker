import XCTest
@testable import Omelette

/// Oversized hook payloads whose bulk sits outside `tool_input` (session's design,
/// 2026-11-02, "oversized hook payloads are dropped whole"). Past `maxLineBytes` the
/// helper keeps only the payload keys the app reads (`HookMain.keptPayloadKeys`) and
/// shrinks `tool_input` as before, so a long `last_assistant_message`, `tool_response`,
/// `prompt` or Codex `input-messages` no longer loses the event. Spawns the built
/// `omelette-hook` against a temp `AgentEventServer`, like
/// `OmeletteHookShrinkVerificationTests`.
final class OmeletteHookOversizedPayloadTests: XCTestCase {
    private final class Box: @unchecked Sendable { var events: [AgentEvent] = [] }

    private var socketURL: URL!
    private var server: AgentEventServer?
    private let box = Box()

    /// ~100 KB of a key the app never reads: alone it puts the line past 64 KB.
    private let bulk = String(repeating: "x", count: 100 * 1024)

    override func setUp() {
        socketURL = AgentFixture.temporarySocketURL()
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: AgentPaths.bundledHelperURL.path),
            "omelette-hook missing at \(AgentPaths.bundledHelperURL.path)"
        )
    }

    override func tearDown() {
        server?.stop()
        server = nil
        try? FileManager.default.removeItem(at: socketURL)
    }

    private func startServer() throws {
        let box = self.box
        let server = AgentEventServer(socketURL: socketURL) { event, _ in box.events.append(event) }
        try server.start()
        self.server = server
    }

    @discardableResult
    private func runHelper(stdin input: String? = nil, arguments: [String] = []) throws -> Int32 {
        let process = Process()
        process.executableURL = AgentPaths.bundledHelperURL
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment[AgentPaths.socketEnvironmentKey] = socketURL.path
        environment[AgentPaths.hookBudgetEnvironmentKey] = "60000"
        process.environment = environment
        let stdinPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = stdinPipe
        try process.run()
        if let input { stdinPipe.fileHandleForWriting.write(Data(input.utf8)) }
        try stdinPipe.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func waitForEvents(_ count: Int, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while box.events.count < count && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return box.events.count >= count
    }

    private func onlyEvent(file: StaticString = #filePath, line: UInt = #line) throws -> AgentEvent {
        XCTAssertTrue(waitForEvents(1), "the oversized event never reached the app", file: file, line: line)
        XCTAssertEqual(server?.droppedCount, 0, file: file, line: line)
        return try XCTUnwrap(box.events.first, file: file, line: line)
    }

    func testAClaudeStopWithALongLastAssistantMessageArrivesAsStopWithoutAToolSummary() throws {
        try startServer()
        let payload = AgentFixture.claude("Stop", sessionID: "sess-stop", extra: #""last_assistant_message":"\#(bulk)""#)

        XCTAssertEqual(try runHelper(stdin: payload), 0)
        let event = try onlyEvent()
        XCTAssertEqual(event.kind, .stop)
        XCTAssertEqual(event.sessionID, "sess-stop")
        XCTAssertEqual(event.cwd, "/Users/me/Desktop/Usage tracker")
        XCTAssertNil(event.toolSummary, "a shrunk Stop has no tool_input, so it gains no tool summary")
        XCTAssertNil(event.toolDetail, "nor the truncation notice")
    }

    func testAClaudePostToolUseWithALargeToolResponseArrivesAsToolFinishedWithItsSummary() throws {
        try startServer()
        let payload = AgentFixture.claude(
            "PostToolUse",
            extra: #""tool_name":"Read","tool_input":{"file_path":"/tmp/Big.swift"},"tool_response":{"content":"\#(bulk)"}"#
        )

        XCTAssertEqual(try runHelper(stdin: payload), 0)
        let event = try onlyEvent()
        XCTAssertEqual(event.kind, .toolFinished)
        XCTAssertEqual(event.toolName, "Read")
        XCTAssertEqual(event.toolSummary, "Read Big.swift")
    }

    func testAClaudeUserPromptSubmitWithALongPromptArrivesAsPromptSubmitted() throws {
        try startServer()
        let payload = AgentFixture.claude("UserPromptSubmit", extra: #""prompt":"\#(bulk)""#)

        XCTAssertEqual(try runHelper(stdin: payload), 0)
        XCTAssertEqual(try onlyEvent().kind, .promptSubmitted)
    }

    func testAnOversizedPermissionPromptNotificationKeepsItsNotificationType() throws {
        try startServer()
        let payload = AgentFixture.claude(
            "Notification",
            extra: #""notification_type":"permission_prompt","message":"\#(bulk)""#
        )

        XCTAssertEqual(try runHelper(stdin: payload), 0)
        XCTAssertEqual(try onlyEvent().kind, .notificationPermission)
    }

    func testASubagentsOversizedEventStaysASubagentEvent() throws {
        try startServer()
        let payload = AgentFixture.claude(
            "Stop",
            extra: #""agent_id":"agent-7","last_assistant_message":"\#(bulk)""#
        )

        XCTAssertEqual(try runHelper(stdin: payload), 0)
        let event = try onlyEvent()
        XCTAssertEqual(event.kind, .stop)
        XCTAssertTrue(event.isSubagent)
    }

    func testACodexHookStopWithALongLastAssistantMessageArrivesAsStopFromCodex() throws {
        try startServer()
        let payload = AgentFixture.codexHook("Stop", extra: #""last_assistant_message":"\#(bulk)""#)

        XCTAssertEqual(try runHelper(stdin: payload, arguments: ["--codex-hook"]), 0)
        let event = try onlyEvent()
        XCTAssertEqual(event.source, .codex)
        XCTAssertEqual(event.kind, .stop)
        XCTAssertEqual(event.sessionID, AgentFixture.codexSessionUUID)
        XCTAssertNil(event.toolSummary)
    }

    func testACodexNotifyWithLongInputMessagesArrivesAsATurnComplete() throws {
        try startServer()
        let payload = #"{"type":"agent-turn-complete","thread-id":"thr-big","turn-id":"turn-2","cwd":"/Users/me/Desktop/Orion Gate","input-messages":["\#(bulk)"],"last-assistant-message":"Done."}"#

        XCTAssertEqual(try runHelper(arguments: ["--codex", payload]), 0)
        let event = try onlyEvent()
        XCTAssertEqual(event.source, .codex)
        XCTAssertEqual(event.kind, .codexTurnComplete)
        XCTAssertEqual(event.sessionID, "thr-big")
        XCTAssertEqual(event.cwd, "/Users/me/Desktop/Orion Gate")
    }

    func testAnOversizedPreToolUseStillShrinksItsToolInput() throws {
        try startServer()
        let payload = AgentFixture.claude(
            "PreToolUse",
            extra: #""tool_name":"Write","tool_input":{"file_path":"/tmp/Notes.txt","content":"\#(bulk)"}"#
        )

        XCTAssertEqual(try runHelper(stdin: payload), 0)
        let event = try onlyEvent()
        XCTAssertEqual(event.kind, .toolStarted)
        XCTAssertEqual(event.toolSummary, "Write Notes.txt")
        XCTAssertEqual(event.toolDetail, "/tmp/Notes.txt\n" + AgentToolSummary.truncationNotice)
    }

    /// Without the word, an oversized start of a resumed session would read as one that does not
    /// say how it began, and its banner would count turns (spec 2026-12-23 backlog closure § P1,
    /// A6).
    func testAnOversizedClaudeSessionStartKeepsHowItBegan() throws {
        try startServer()
        let payload = AgentFixture.claude("SessionStart", extra: #""source":"resume","blob":"\#(bulk)""#)

        XCTAssertEqual(try runHelper(stdin: payload), 0)
        let event = try onlyEvent()
        XCTAssertEqual(event.kind, .sessionStart)
        XCTAssertEqual(event.startSource, "resume")
    }

    func testAnOversizedCodexSessionStartKeepsHowItBegan() throws {
        try startServer()
        let payload = AgentFixture.codexHook("SessionStart", extra: #""source":"clear","blob":"\#(bulk)""#)

        XCTAssertEqual(try runHelper(stdin: payload, arguments: ["--codex-hook"]), 0)
        let event = try onlyEvent()
        XCTAssertEqual(event.source, .codex)
        XCTAssertEqual(event.kind, .sessionStart)
        XCTAssertEqual(event.startSource, "clear")
    }

    /// UX pass 2026-12-23 § U1, O1: the marks stand beside Allow however long the command is.
    func testAnOversizedCommandKeepsTheFlagsThatChangeHowItRuns() throws {
        try startServer()
        let payload = AgentFixture.claude(
            "PreToolUse",
            extra: #""tool_name":"Bash","tool_input":{"command":"\#(bulk)","dangerouslyDisableSandbox":true,"run_in_background":true}"#
        )

        XCTAssertEqual(try runHelper(stdin: payload), 0)
        XCTAssertEqual(try onlyEvent().toolRunMarks, AgentRunMarks(sandboxOff: true, inBackground: true))
    }

    /// A long prompt is where the name comes with one (spec 2026-12-23 features 4.5 § F4).
    func testAnOversizedPromptKeepsTheSessionsName() throws {
        try startServer()
        let payload = AgentFixture.claude("UserPromptSubmit", extra: #""session_title":"auth refactor","prompt":"\#(bulk)""#)

        XCTAssertEqual(try runHelper(stdin: payload), 0)
        let event = try onlyEvent()
        XCTAssertEqual(event.kind, .promptSubmitted)
        XCTAssertEqual(event.sessionTitle, "auth refactor")
    }

    /// Kept only at a name's size: a longer one would leave the line too long to send, and the
    /// event would go with it.
    func testAnOversizedNameIsDroppedAndItsPromptStillArrives() throws {
        try startServer()
        let names = [String(repeating: "a", count: 2_048), String(repeating: "a", count: 2_049), bulk]
        for (index, name) in names.enumerated() {
            let payload = AgentFixture.claude("UserPromptSubmit", extra: #""session_title":"\#(name)","prompt":"\#(bulk)""#)
            XCTAssertEqual(try runHelper(stdin: payload), 0)
            XCTAssertTrue(waitForEvents(index + 1), "\(name.count) bytes of name took the event with them")
        }
        XCTAssertEqual(server?.droppedCount, 0)
        XCTAssertEqual(box.events.map(\.kind), Array(repeating: AgentEvent.Kind.promptSubmitted, count: 3))
        XCTAssertEqual(box.events.map { $0.sessionTitle != nil }, [true, false, false])
    }

    /// Spec 2026-12-23 features 4.5 § F5: a long answer must not cost the row what it waits for.
    func testAnOversizedStopKeepsTheAgentsItWaitsFor() throws {
        try startServer()
        let payload = CapturedTurn.plainStop(message: bulk, tasks: "[\(CapturedTurn.runningAgent)]")

        XCTAssertEqual(try runHelper(stdin: payload), 0)
        let event = try onlyEvent()
        let history = socketURL.deletingPathExtension().appendingPathExtension("jsonl")
        let state = MainActor.assumeIsolated { () -> AgentState? in
            let store = AgentSessionStore(historyURL: history)
            store.apply(event, now: event.receivedAt)
            return store.sessions.first?.state
        }
        XCTAssertEqual(state, .working)
    }

    /// Typed from the documentation (`DocumentedTurn.failed`), with a long message.
    func testAnOversizedFailedTurnKeepsItsError() throws {
        try startServer()
        let payload = DocumentedTurn.failed("server_error")
            .replacingOccurrences(of: "API Error: Rate limit reached", with: bulk)

        XCTAssertEqual(try runHelper(stdin: payload), 0)
        let event = try onlyEvent()
        XCTAssertEqual(event.kind, .turnFailed)
        XCTAssertEqual(event.turnError, "server_error")
    }

    /// Typed from the documentation (`DocumentedTurn.interrupt`), with a long `via`. Without its
    /// `reason` a rewind would read as an interrupt of the user's.
    func testAnOversizedInterruptArrivesAsTheSmallOneDoes() throws {
        try startServer()
        let small = DocumentedTurn.interrupt(reason: "rewind")
        let payload = small.replacingOccurrences(of: #""via":"terminal""#, with: #""via":"\#(bulk)""#)
        XCTAssertGreaterThan(payload.utf8.count, AgentEventDecoder.maxLineBytes)

        XCTAssertEqual(try runHelper(stdin: small), 0)
        XCTAssertTrue(waitForEvents(1))
        XCTAssertEqual(try runHelper(stdin: payload), 0)
        XCTAssertTrue(waitForEvents(2), "the oversized event never reached the app")
        XCTAssertEqual(server?.droppedCount, 0)
        XCTAssertEqual(box.events.map(\.kind), [.turnCut, .turnCut])
    }

    /// Kept only at a word's size: a longer one would leave the line too long to send.
    func testAReasonTooLongForTheLineDoesNotCostTheInterrupt() throws {
        try startServer()

        XCTAssertEqual(try runHelper(stdin: DocumentedTurn.interrupt(reason: bulk)), 0)
        let event = try onlyEvent()
        XCTAssertEqual(event.kind, .interrupted)
        XCTAssertEqual(event.sessionID, CapturedTurn.sessionID)
    }

    /// The list itself can be what makes the payload too big: descriptions and commands stay here.
    func testAnOversizedTaskListArrivesAsACountPerType() throws {
        try startServer()
        let task = CapturedTurn.runningAgent.replacingOccurrences(of: "Run sleep 40 in background", with: bulk)
        let ended = CapturedTurn.runningAgent
            .replacingOccurrences(of: #""status":"running""#, with: #""status":"completed""#)
        let shell = DocumentedTurn.shellTask.replacingOccurrences(of: "tail -f /var/log/syslog", with: bulk)
        let tasks = [task, task, shell, ended, #"{"id":"c"}"#].joined(separator: ",")

        XCTAssertEqual(try runHelper(stdin: CapturedTurn.plainStop(message: "ok", tasks: "[\(tasks)]")), 0)
        XCTAssertEqual(try onlyEvent().backgroundTasks, ["subagent": 2, "shell": 1])
    }
}
