import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1, O2 and O21: what a person reads before pressing Allow, the press
/// itself and the line a decision leaves. The words are driven from the hook's payload to the row's,
/// the buttons' and the banner's.
@MainActor
final class AgentHeldRequestVerificationTests: XCTestCase {
    private var directory: URL!
    private var store: AgentSessionStore!
    private var presence: PresenceMonitor!
    private var peers: [Int32] = []
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentHeldRequestVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = AgentSessionStore(historyURL: directory.appendingPathComponent("agent-sessions.jsonl"))
        // The user is elsewhere, so a request is held.
        presence = PresenceMonitor(frontmost: { (1, "com.other.app") }, hostHasVisibleWindow: { _ in true })
    }

    override func tearDown() async throws {
        for peer in peers { close(peer) }
        peers = []
        try? FileManager.default.removeItem(at: directory)
    }

    private func held(_ input: [String: Any]) throws -> PendingPermission {
        let toolInput = String(decoding: try JSONSerialization.data(withJSONObject: input), as: UTF8.self)
        let payload = AgentFixture.claude("PermissionRequest", extra: #""tool_name":"Bash","tool_input":\#(toolInput)"#)
        let event = try AgentEventDecoder.decode(
            AgentFixture.envelope(payload: payload, requestID: AgentFixture.requestID)
        )
        let broker = PermissionBroker(
            store: store, presence: presence, featureEnabled: { true },
            traces: AgentRowTraces(after: { _, _ in }, announce: { _ in })
        )
        let pair = AgentFixture.replyPair()
        peers.append(pair.peer)
        broker.register(event: event, reply: pair.reply, session: nil, now: t0)
        return try XCTUnwrap(broker.pending.first)
    }

    /// Every string that names the call: the row's, both buttons' and the banner's.
    private func surfaces(_ request: PendingPermission) -> [String: String] {
        let look = AgentRowText.heldLook(of: request)
        return [
            "row summary": look.summary,
            "row spoken summary": look.spokenSummary,
            "row excerpt": look.excerpt ?? "",
            "row full text": look.fullText ?? "",
            "Allow's label": AgentRowText.answerLabel("Allow", held: request, project: "alpha"),
            "Deny's label": AgentRowText.answerLabel("Deny", held: request, project: "alpha"),
            "banner subtitle": AgentNotificationRules.permissionSubtitle(
                toolName: request.toolName, attention: request.attention, marks: request.runMarks
            ),
            "banner body": AgentNotificationRules.permissionBody(
                headline: request.toolSummary, detail: request.detail, isDescription: request.summaryIsDescription
            ),
        ]
    }

    /// Scalars that are not drawn, or that draw the line in another order.
    private static let hostile: [UInt32] = [
        0x00, 0x07, 0x08, 0x0B, 0x0C, 0x0D, 0x1B, 0x7F, 0x85, 0x9B, 0x061C, 0x200B, 0x200E, 0x200F,
        0x2028, 0x2029, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069, 0xFEFF,
        0xE0001, 0xE0041,
    ]

    private func assertNothingHidden(_ request: PendingPermission, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        for (surface, text) in surfaces(request) {
            let found = text.unicodeScalars.filter { Self.hostile.contains($0.value) }.map { String($0.value, radix: 16) }
            XCTAssertEqual(found, [], "\(name), \(surface): \(text.debugDescription)", file: file, line: line)
        }
    }

    func testNoHostileCharacterReachesWhatAPersonReadsBeforePressing() throws {
        let all = String(String.UnicodeScalarView(Self.hostile.compactMap(Unicode.Scalar.init)))
        let command = "echo safe\u{202E}\(all)rm -rf ~\nsecond \u{2066}line\nthird\u{200B}\nfourth\u{1B}[2K"

        let plain = try held(["command": command])
        assertNothingHidden(plain, "a command nobody described")
        let described = try held(["command": command, "description": "Say \u{202E}hello\u{1B}\(all)"])
        assertNothingHidden(described, "a described command")
        let oneLine = try held(["command": "ls \u{202E} ~\u{1B}"])
        assertNothingHidden(oneLine, "one short line")

        // Written out, not dropped: the reader sees that something is there.
        for (name, request) in [("plain", plain), ("described", described), ("one line", oneLine)] {
            let texts = surfaces(request)
            for surface in ["row excerpt", "Allow's label", "banner body"] {
                XCTAssertTrue(texts[surface]?.contains(#"\u{202E}"#) == true, "\(name), \(surface): \(texts[surface] ?? "")")
            }
        }
        XCTAssertTrue(surfaces(described)["row summary"]?.contains(#"\u{1B}"#) == true)
    }

    /// A line of spaces and tabs is as empty as no line and is left out. A line of any other space
    /// is a word to a shell: it is written out and counts towards the three.
    func testLinesOfSpacesAndTabsAreLeftOutAndALineOfAnyOtherSpaceIsWrittenOutAndCounts() throws {
        let padding = String(repeating: " \n\t\n\u{00A0}\n\u{3000}\n", count: 20)
        let texts = surfaces(try held(["command": padding + "rm -rf ~", "description": "Say hello"]))
        XCTAssertEqual(texts["row excerpt"], "\\u{A0}\n\\u{3000}\n\\u{A0} …")
        XCTAssertEqual(texts["banner body"], "“Say hello”\n\\u{A0} …")
        XCTAssertTrue(texts["Allow's label"]?.hasPrefix(#"Allow Bash: \u{A0}, more lines follow, in "#) == true, texts["Allow's label"] ?? "")
    }

    // MARK: The press

    /// The rows' Allow and Deny go through `AgentsSection.answer`, and the half second is asked
    /// there, of the press's own moment: a request the list never drew starts its half second with
    /// this press, so one half a second later answers. No request here is held by anyone.
    func testARowsPressAsksTheArmingRule() {
        var session = Fixture.agentSession(state: .needsYou)
        session.pendingPermissionID = "u1-never-held"
        for decision in [PermissionDecision.allow, .deny] {
            var arming = AgentArming()
            AgentsSection.answer(session, decision, arming: &arming)
            XCTAssertTrue(
                arming.press("u1-never-held", now: AgentArming.uptime + AgentArmingRules.delay),
                "\(decision.rawValue): the press never asked"
            )
        }
    }

    // MARK: The line

    /// Allow, then Allow again on the session's next request inside the two seconds.
    func testASecondAllowWithinTheTwoSecondsGetsItsOwnTwoSeconds() {
        var timers: [@MainActor () -> Void] = []
        let traces = AgentRowTraces(after: { _, run in timers.append(run) }, announce: { _ in })
        let first = Fixture.heldRequest(id: "r1", summary: "npm test")
        let second = Fixture.heldRequest(id: "r2", summary: "npm run lint")

        traces.show(AgentRowTrace(kind: .allowed, request: first), for: "claude:s1")
        traces.show(AgentRowTrace(kind: .allowed, request: second), for: "claude:s1")
        timers[0]()

        XCTAssertEqual(traces.bySession["claude:s1"]?.request?.id, "r2", "the first line's timer is not the second's")
        timers[1]()
        XCTAssertNil(traces.bySession["claude:s1"])
    }
}

/// UX pass 2026-12-23 § U1, O1 and the ruling on the flags' spellings: a flag sent as the string
/// "true" or as 1 is on, however long the command beside it. Spawns the built `omelette-hook`
/// against a temp socket, as `OmeletteHookOversizedPayloadTests` does.
final class AgentOversizedFlagSpellingVerificationTests: XCTestCase {
    private final class Box: @unchecked Sendable { var events: [AgentEvent] = [] }

    private var socketURL: URL!
    private var server: AgentEventServer?
    private let box = Box()

    override func setUp() {
        socketURL = AgentFixture.temporarySocketURL()
    }

    override func tearDown() {
        server?.stop()
        server = nil
        try? FileManager.default.removeItem(at: socketURL)
    }

    private func send(_ payload: String) throws -> AgentEvent {
        let box = self.box
        box.events = []
        let process = Process()
        process.executableURL = AgentPaths.bundledHelperURL
        var environment = ProcessInfo.processInfo.environment
        environment[AgentPaths.socketEnvironmentKey] = socketURL.path
        environment[AgentPaths.hookBudgetEnvironmentKey] = "60000"
        process.environment = environment
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        input.fileHandleForWriting.write(Data(payload.utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        let deadline = Date().addingTimeInterval(3)
        while box.events.isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return try XCTUnwrap(box.events.first, "the event never reached the app")
    }

    func testAFlagSpelledAsAStringOrAsOneSurvivesACommandTooLongForTheWire() throws {
        let box = self.box
        let server = AgentEventServer(socketURL: socketURL) { event, _ in box.events.append(event) }
        try server.start()
        self.server = server
        let bulk = String(repeating: "x", count: 100 * 1024)

        for value in [#""true""#, #"" TRUE ""#, "1"] {
            let payload = AgentFixture.claude(
                "PreToolUse",
                extra: #""tool_name":"Bash","tool_input":{"command":"\#(bulk)","dangerouslyDisableSandbox":\#(value),"run_in_background":\#(value)}"#
            )
            let event = try send(payload)
            XCTAssertEqual(event.toolRunMarks, AgentRunMarks(sandboxOff: true, inBackground: true), value)
            XCTAssertTrue(event.toolDetail?.hasSuffix(AgentToolSummary.truncationNotice) == true, "cut, and said so")
        }
    }
}
