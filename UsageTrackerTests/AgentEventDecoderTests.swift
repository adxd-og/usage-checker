import XCTest
@testable import Omelette

final class AgentEventDecoderTests: XCTestCase {
    private func decode(_ payload: String, source: String = "claude") throws -> AgentEvent {
        try AgentEventDecoder.decode(AgentFixture.envelope(source: source, payload: payload))
    }

    // MARK: Claude events

    func testSessionStart() throws {
        let event = try decode(AgentFixture.sessionStart)
        XCTAssertEqual(event.source, .claude)
        XCTAssertEqual(event.kind, .sessionStart)
        XCTAssertEqual(event.sessionID, "sess-1")
        XCTAssertEqual(event.cwd, "/Users/me/Desktop/Usage tracker")
        XCTAssertNil(event.toolName)
        XCTAssertNil(event.toolSummary)
        XCTAssertFalse(event.isSubagent)
        XCTAssertEqual(event.host, AgentHostInfo(pid: 4242, bundleID: "com.googlecode.iterm2", tty: "/dev/ttys004"))
        XCTAssertEqual(event.receivedAt.timeIntervalSince1970, 1_756_800_000.123, accuracy: 0.001)
    }

    func testUserPromptSubmit() throws {
        XCTAssertEqual(try decode(AgentFixture.userPromptSubmit).kind, .promptSubmitted)
    }

    /// The notice is the call's detail and never its headline, which `status.json` and the "finished"
    /// banner carry. The row and the needs-you banner read it there (`AgentSession.shownActivity`).
    func testACutCallThatShowsNothingCarriesTheNoticeAndNoActivityLine() throws {
        let extra = #""tool_name":"Bash","tool_input":{"command":"  ","_omelette_truncated":true}"#
        for event in [
            try decode(AgentFixture.claude("PermissionRequest", extra: extra)),
            try decodeCodexHook(AgentFixture.codexHook("PermissionRequest", extra: extra)),
        ] {
            XCTAssertNil(event.toolSummary)
            XCTAssertEqual(event.toolDetail, AgentToolSummary.truncationNotice)
        }
        XCTAssertNil(try decode(AgentFixture.stop).toolDetail, "no tool, no notice")
    }

    func testPreToolUseCarriesTheToolSummary() throws {
        let event = try decode(AgentFixture.preToolUseBash)
        XCTAssertEqual(event.kind, .toolStarted)
        XCTAssertEqual(event.toolName, "Bash")
        XCTAssertEqual(event.toolSummary, "Regenerate the project")
    }

    func testAnEventSaysWhetherItsSummaryIsTheAgentsOwnDescription() throws {
        XCTAssertTrue(try decode(AgentFixture.preToolUseBash).toolSummaryIsDescription)
        XCTAssertFalse(try decode(AgentFixture.postToolUseBash).toolSummaryIsDescription, "no description")
        XCTAssertFalse(try decode(AgentFixture.stop).toolSummaryIsDescription, "no tool")
        XCTAssertTrue(try decodeCodexHook(AgentFixture.codexHookPreToolUseBash).toolSummaryIsDescription)
    }

    func testPostToolUse() throws {
        let event = try decode(AgentFixture.postToolUseBash)
        XCTAssertEqual(event.kind, .toolFinished)
        XCTAssertEqual(event.toolName, "Bash")
        XCTAssertEqual(event.toolSummary, "xcodegen generate")
    }

    func testPermissionRequest() throws {
        let event = try decode(AgentFixture.permissionRequestEdit)
        XCTAssertEqual(event.kind, .permissionRequested)
        XCTAssertEqual(event.toolSummary, "Edit WalletView.swift")
    }

    func testNotificationVariants() throws {
        XCTAssertEqual(try decode(AgentFixture.notificationPermission).kind, .notificationPermission)
        XCTAssertEqual(try decode(AgentFixture.notificationIdle).kind, .notificationIdle)
        XCTAssertEqual(try decode(AgentFixture.notificationOther).kind, .unknown("Notification:auth_success"))
    }

    func testStopAndSessionEnd() throws {
        XCTAssertEqual(try decode(AgentFixture.stop).kind, .stop)
        XCTAssertEqual(try decode(AgentFixture.sessionEnd).kind, .sessionEnd)
    }

    func testSubagentEventsAreFlagged() throws {
        let event = try decode(AgentFixture.subagentPreToolUse)
        XCTAssertTrue(event.isSubagent)
        XCTAssertEqual(event.kind, .toolStarted)
        XCTAssertEqual(event.toolSummary, "Grep AgentEvent")
    }

    func testUnknownHookEventKeepsItsName() throws {
        XCTAssertEqual(try decode(AgentFixture.unknownEvent).kind, .unknown("SubagentStop"))
    }

    // MARK: Codex

    func testCodexTurnComplete() throws {
        let event = try decode(AgentFixture.codexTurnComplete, source: "codex")
        XCTAssertEqual(event.source, .codex)
        XCTAssertEqual(event.kind, .codexTurnComplete)
        XCTAssertEqual(event.sessionID, "thr-9")
        XCTAssertEqual(event.cwd, "/Users/me/Desktop/Orion Gate")
        XCTAssertNil(event.toolName)
        XCTAssertFalse(event.isSubagent)
    }

    func testCodexUnknownType() throws {
        let event = try decode(#"{"type":"agent-approval-needed","thread-id":"thr-9"}"#, source: "codex")
        XCTAssertEqual(event.kind, .unknown("agent-approval-needed"))
    }

    // MARK: Codex hooks

    private func decodeCodexHook(_ payload: String, requestID: String? = nil) throws -> AgentEvent {
        try AgentEventDecoder.decode(
            AgentFixture.envelope(source: "codex", payload: payload, requestID: requestID, transport: "hook")
        )
    }

    func testCodexHookEventsMapLikeClaudes() throws {
        let cases: [(String, AgentEvent.Kind)] = [
            ("SessionStart", .sessionStart),
            ("UserPromptSubmit", .promptSubmitted),
            ("PreToolUse", .toolStarted),
            ("PostToolUse", .toolFinished),
            ("PermissionRequest", .permissionRequested),
            ("Stop", .stop),
            ("SessionEnd", .sessionEnd),
            ("PreCompact", .unknown("PreCompact")),
        ]
        for (name, kind) in cases {
            let event = try decodeCodexHook(AgentFixture.codexHook(name))
            XCTAssertEqual(event.kind, kind, name)
            XCTAssertEqual(event.source, .codex, name)
            XCTAssertFalse(event.isSubagent, name)
        }
    }

    func testCodexHookCarriesTheToolAndItsSummary() throws {
        let event = try decodeCodexHook(AgentFixture.codexHookPreToolUseBash)
        XCTAssertEqual(event.toolName, "Bash")
        XCTAssertEqual(event.toolSummary, "Run the tests", "Codex Bash carries a description like Claude's")
        XCTAssertEqual(event.toolDetail, "cargo test")
        XCTAssertNil(event.attention)
    }

    func testCodexHookPermissionRequestCarriesItsRequestID() throws {
        let event = try decodeCodexHook(
            AgentFixture.codexHookPermissionRequestApplyPatch, requestID: AgentFixture.requestID
        )
        XCTAssertEqual(event.kind, .permissionRequested)
        XCTAssertEqual(event.requestID, AgentFixture.requestID)

        let other = try decodeCodexHook(AgentFixture.codexHookPreToolUseBash, requestID: AgentFixture.requestID)
        XCTAssertNil(other.requestID, "only a PermissionRequest can be held")
    }

    // MARK: How a session began (spec 2026-12-23 backlog closure § P1, A6)

    func testASessionStartCarriesHowItBegan() throws {
        for source in ["startup", "resume", "clear", "compact", "fork"] {
            let extra = #""source":"\#(source)""#
            let claude = try decode(AgentFixture.claude("SessionStart", extra: extra))
            XCTAssertEqual(claude.startSource, source, "claude")
            XCTAssertEqual(claude.source, .claude, "the envelope's source is another key")
            let codex = try decodeCodexHook(AgentFixture.codexHook("SessionStart", extra: extra))
            XCTAssertEqual(codex.startSource, source, "codex")
        }
    }

    func testOnlyASessionStartWithATextSourceCarriesOne() throws {
        let text = #""source":"startup""#
        XCTAssertNil(try decode(AgentFixture.claude("SessionStart")).startSource, "no key")
        XCTAssertNil(try decode(AgentFixture.claude("SessionStart", extra: #""source":null"#)).startSource)
        XCTAssertNil(try decode(AgentFixture.claude("SessionStart", extra: #""source":7"#)).startSource)
        XCTAssertNil(try decode(AgentFixture.claude("UserPromptSubmit", extra: text)).startSource)
        XCTAssertNil(try decodeCodexHook(AgentFixture.codexHook("Stop", extra: text)).startSource)
        XCTAssertNil(try decode(AgentFixture.codexTurnComplete, source: "codex").startSource, "notify")
    }

    /// The hook's `session_id` and the rollout file name have to produce the same
    /// `codex:<uuid>` session, or a Codex session shows up twice in the popover.
    func testCodexHookSessionIDMatchesTheRolloutFileName() throws {
        let event = try decodeCodexHook(AgentFixture.codexHookSessionStart)
        let scanned = PassiveSessionScanner.codexSessionID(fileName: AgentFixture.codexRolloutFileName)

        XCTAssertEqual(event.sessionID, scanned)
        XCTAssertEqual(
            AgentSession.makeID(source: .codex, sessionID: event.sessionID),
            "codex:\(AgentFixture.codexSessionUUID)"
        )
    }

    func testCodexHookRejectsMissingFields() {
        func assertMissing(_ payload: String, _ field: String, line: UInt = #line) {
            let data = AgentFixture.envelope(source: "codex", payload: payload, transport: "hook")
            XCTAssertThrowsError(try AgentEventDecoder.decode(data), line: line) { error in
                XCTAssertEqual(error as? AgentEventDecoder.Error, .missingField(field), line: line)
            }
        }
        assertMissing(#"{"session_id":"019fd6d6-94a9-7611-a007-3c094955e537","cwd":"/x"}"#, "hook_event_name")
        assertMissing(#"{"hook_event_name":"Stop","cwd":"/x"}"#, "session_id")
        assertMissing(#"{"hook_event_name":"Stop","session_id":""}"#, "session_id")
    }

    func testACodexEnvelopeWithoutTransportIsStillNotify() throws {
        let event = try AgentEventDecoder.decode(
            AgentFixture.envelope(source: "codex", payload: AgentFixture.codexTurnComplete)
        )
        XCTAssertEqual(event.kind, .codexTurnComplete)
        XCTAssertEqual(event.sessionID, "thr-9")

        let explicit = try AgentEventDecoder.decode(
            AgentFixture.envelope(source: "codex", payload: AgentFixture.codexTurnComplete, transport: "notify")
        )
        XCTAssertEqual(explicit.kind, .codexTurnComplete)
    }

    // MARK: Envelope validation

    func testNullHostFieldsDecodeAsNil() throws {
        let data = AgentFixture.envelope(payload: AgentFixture.stop, host: #"{"pid":null,"bundle_id":null,"tty":null}"#)
        XCTAssertEqual(try AgentEventDecoder.decode(data).host, .none)
        let missing = Data(#"{"v":1,"source":"claude","helper_version":1,"received_at":1,"payload":\#(AgentFixture.stop)}"#.utf8)
        XCTAssertEqual(try AgentEventDecoder.decode(missing).host, .none)
    }

    func testRejectsNonJSON() {
        XCTAssertThrowsError(try AgentEventDecoder.decode(Data("not json\n".utf8))) { error in
            XCTAssertEqual(error as? AgentEventDecoder.Error, .notJSON)
        }
        XCTAssertThrowsError(try AgentEventDecoder.decode(Data("[1,2,3]".utf8))) { error in
            XCTAssertEqual(error as? AgentEventDecoder.Error, .notJSON)
        }
    }

    func testAcceptsV1AndV2RejectsOthers() throws {
        XCTAssertEqual(try AgentEventDecoder.decode(AgentFixture.envelope(payload: AgentFixture.stop, v: 1)).kind, .stop)
        XCTAssertEqual(try AgentEventDecoder.decode(AgentFixture.envelope(payload: AgentFixture.stop, v: 2)).kind, .stop)
        XCTAssertThrowsError(try AgentEventDecoder.decode(AgentFixture.envelope(payload: AgentFixture.stop, v: 3))) { error in
            XCTAssertEqual(error as? AgentEventDecoder.Error, .unsupportedVersion(3))
        }
        let noVersion = Data(#"{"source":"claude","payload":\#(AgentFixture.stop)}"#.utf8)
        XCTAssertThrowsError(try AgentEventDecoder.decode(noVersion)) { error in
            XCTAssertEqual(error as? AgentEventDecoder.Error, .missingField("v"))
        }
    }

    // MARK: Request id (wire v2)

    func testPermissionRequestCarriesItsRequestID() throws {
        let data = AgentFixture.envelope(payload: AgentFixture.permissionRequestEdit, requestID: AgentFixture.requestID)
        let event = try AgentEventDecoder.decode(data)
        XCTAssertEqual(event.kind, .permissionRequested)
        XCTAssertEqual(event.requestID, AgentFixture.requestID)
    }

    func testRequestIDIsNilWhenAbsentOrMalformed() throws {
        XCTAssertNil(try AgentEventDecoder.decode(AgentFixture.envelope(payload: AgentFixture.permissionRequestEdit)).requestID,
                     "a v1 helper sends no id")
        for bad in ["", "0123", String(repeating: "g", count: 32), AgentFixture.requestID.uppercased(),
                    AgentFixture.requestID + "0", "\\\"; drop table"] {   // JSON-escaped quote: a valid string, not a valid id
            let data = AgentFixture.envelope(payload: AgentFixture.permissionRequestEdit, requestID: bad)
            XCTAssertNil(try AgentEventDecoder.decode(data).requestID, "accepted \(bad)")
        }
        let numeric = Data(#"{"v":2,"source":"claude","request_id":42,"payload":\#(AgentFixture.permissionRequestEdit)}"#.utf8)
        XCTAssertNil(try AgentEventDecoder.decode(numeric).requestID)
    }

    func testRequestIDIsIgnoredOnOtherEvents() throws {
        let data = AgentFixture.envelope(payload: AgentFixture.preToolUseBash, requestID: AgentFixture.requestID)
        XCTAssertNil(try AgentEventDecoder.decode(data).requestID, "only a PermissionRequest can be held")
    }

    func testRejectsMissingFields() {
        func assertMissing(_ data: Data, _ field: String, line: UInt = #line) {
            XCTAssertThrowsError(try AgentEventDecoder.decode(data), line: line) { error in
                XCTAssertEqual(error as? AgentEventDecoder.Error, .missingField(field), line: line)
            }
        }
        assertMissing(Data(#"{"v":1,"payload":{}}"#.utf8), "source")
        assertMissing(AgentFixture.envelope(source: "gemini", payload: AgentFixture.stop), "source")
        assertMissing(Data(#"{"v":1,"source":"claude"}"#.utf8), "payload")
        assertMissing(AgentFixture.envelope(payload: #"{"session_id":"s","cwd":"/x"}"#), "hook_event_name")
        assertMissing(AgentFixture.envelope(payload: #"{"hook_event_name":"Stop","cwd":"/x"}"#), "session_id")
        assertMissing(AgentFixture.envelope(payload: #"{"hook_event_name":"Stop","session_id":""}"#), "session_id")
        assertMissing(AgentFixture.envelope(source: "codex", payload: #"{"thread-id":"t"}"#), "type")
        assertMissing(AgentFixture.envelope(source: "codex", payload: #"{"type":"agent-turn-complete"}"#), "thread-id")
    }

    func testRejectsLinesOver64KB() {
        let padding = String(repeating: "p", count: 64 * 1024)
        let big = AgentFixture.envelope(payload: AgentFixture.claude("Stop", extra: #""pad":"\#(padding)""#))
        XCTAssertGreaterThan(big.count, AgentEventDecoder.maxLineBytes)
        XCTAssertThrowsError(try AgentEventDecoder.decode(big)) { error in
            XCTAssertEqual(error as? AgentEventDecoder.Error, .tooLarge)
        }
        // Exactly at the cap is fine: pad a valid envelope with trailing spaces (JSON allows them).
        var atCap = AgentFixture.envelope(payload: AgentFixture.stop)
        atCap.append(Data(String(repeating: " ", count: AgentEventDecoder.maxLineBytes - atCap.count).utf8))
        XCTAssertEqual(atCap.count, AgentEventDecoder.maxLineBytes)
        XCTAssertNoThrow(try AgentEventDecoder.decode(atCap))
    }

    func testTheDecoderFillsTheCmuxIDsFromTheHostObject() throws {
        let host = #"{"pid":900,"bundle_id":"com.cmuxterm.app","tty":null,"cmux_workspace":"ws-7","cmux_surface":"sf-3","cmux_socket":"/tmp/cmux.sock"}"#
        let line = Data((#"{"v":2,"source":"claude","helper_version":2,"received_at":1788000000,"host":"# + host + #","payload":{"hook_event_name":"Stop","session_id":"sess-1"}}"#).utf8)

        let event = try AgentEventDecoder.decode(line)

        XCTAssertEqual(event.host.bundleID, "com.cmuxterm.app")
        XCTAssertEqual(event.host.cmuxWorkspace, "ws-7")
        XCTAssertEqual(event.host.cmuxSurface, "sf-3")
        XCTAssertEqual(event.host.cmuxSocket, "/tmp/cmux.sock")
    }

    func testAHostObjectWithoutCmuxKeysLeavesThemNil() throws {
        let host = #"{"pid":4242,"bundle_id":"com.googlecode.iterm2","tty":"/dev/ttys004"}"#
        let line = Data((#"{"v":2,"source":"claude","helper_version":2,"received_at":1788000000,"host":"# + host + #","payload":{"hook_event_name":"Stop","session_id":"sess-1"}}"#).utf8)

        let event = try AgentEventDecoder.decode(line)

        XCTAssertNil(event.host.cmuxWorkspace)
        XCTAssertNil(event.host.cmuxSurface)
        XCTAssertNil(event.host.cmuxSocket)
    }

    func testTheDecoderFillsTheTmuxAddressFromTheHostObject() throws {
        let host = #"{"pid":null,"bundle_id":null,"tty":"/dev/ttys012","tmux_socket":"/private/tmp/tmux-501/default","tmux_pane":"%3","tmux_bin":"/opt/homebrew/bin/tmux"}"#
        let line = Data((#"{"v":2,"source":"claude","helper_version":2,"received_at":1788000000,"host":"# + host + #","payload":{"hook_event_name":"Stop","session_id":"sess-1"}}"#).utf8)

        let event = try AgentEventDecoder.decode(line)

        XCTAssertNil(event.host.pid, "under tmux the walk ends at the server")
        XCTAssertEqual(event.host.tty, "/dev/ttys012")
        XCTAssertEqual(event.host.tmuxSocket, "/private/tmp/tmux-501/default")
        XCTAssertEqual(event.host.tmuxPane, "%3")
        XCTAssertEqual(event.host.tmuxBinary, "/opt/homebrew/bin/tmux")
    }

    func testAHostObjectWithoutTmuxKeysLeavesThemNil() throws {
        let host = #"{"pid":4242,"bundle_id":"com.googlecode.iterm2","tty":"/dev/ttys004"}"#
        let line = Data((#"{"v":2,"source":"claude","helper_version":2,"received_at":1788000000,"host":"# + host + #","payload":{"hook_event_name":"Stop","session_id":"sess-1"}}"#).utf8)

        let event = try AgentEventDecoder.decode(line)

        XCTAssertNil(event.host.tmuxSocket)
        XCTAssertNil(event.host.tmuxPane)
        XCTAssertNil(event.host.tmuxBinary)
    }

    /// A helper that reported the socket and the pane but could not read the server's
    /// own path (the server had gone) is still a usable address — the app falls back
    /// to tmux's usual install paths.
    func testATmuxAddressWithoutABinaryStillDecodes() throws {
        let host = #"{"pid":null,"bundle_id":null,"tty":"/dev/ttys012","tmux_socket":"/private/tmp/tmux-501/default","tmux_pane":"%0"}"#
        let line = Data((#"{"v":2,"source":"claude","helper_version":2,"received_at":1788000000,"host":"# + host + #","payload":{"hook_event_name":"Stop","session_id":"sess-1"}}"#).utf8)

        let event = try AgentEventDecoder.decode(line)

        XCTAssertEqual(event.host.tmuxSocket, "/private/tmp/tmux-501/default")
        XCTAssertEqual(event.host.tmuxPane, "%0")
        XCTAssertNil(event.host.tmuxBinary)
    }
}

extension AgentEventDecoderTests {
    func testTheDecoderFillsTheDetailAndTheAttention() throws {
        let bash = try decode(AgentFixture.preToolUseBash)
        XCTAssertEqual(bash.toolSummary, "Regenerate the project")
        XCTAssertEqual(bash.toolDetail, "xcodegen generate")
        XCTAssertNil(bash.attention)

        let question = try decode(AgentFixture.claude(
            "PreToolUse",
            extra: #""tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Tabs or spaces?","header":"Style","multiSelect":false,"options":[{"label":"Tabs"},{"label":"Spaces"}]}]}"#
        ))
        XCTAssertEqual(question.kind, .toolStarted)
        XCTAssertEqual(question.toolSummary, "Question: Tabs or spaces?")
        XCTAssertEqual(question.toolDetail, "Tabs or spaces?\n• Tabs\n• Spaces")
        XCTAssertEqual(question.attention, .question(count: 1, multiSelect: false))

        let plan = try decode(AgentFixture.claude(
            "PreToolUse",
            extra: ##""tool_name":"ExitPlanMode","tool_input":{"plan":"# Rework the ring\n\nStep one."}"##
        ))
        XCTAssertEqual(plan.toolSummary, "Plan ready for review: Rework the ring")
        XCTAssertEqual(plan.attention, .plan)
    }

    // MARK: The session's own name (spec 2026-12-23 features 4.5 § F4)

    func testAStartAndAPromptCarryTheNameTheUserGaveTheSession() throws {
        for event in ["SessionStart", "UserPromptSubmit"] {
            let named = try decode(AgentFixture.claude(event, extra: #""session_title":"auth refactor""#))
            XCTAssertEqual(named.sessionTitle, "auth refactor", event)
        }
        let raw = try decode(AgentFixture.claude("UserPromptSubmit", extra: #""session_title":" auth\u202e  refactor\n""#))
        XCTAssertEqual(raw.sessionTitle, "auth refactor", "cleaned where it enters")
    }

    func testNothingElseNamesASession() throws {
        let title = #""session_title":"auth refactor""#
        XCTAssertNil(try decode(AgentFixture.claude("Stop", extra: title)).sessionTitle)
        XCTAssertNil(try decode(AgentFixture.claude("PreToolUse", extra: title + #","tool_name":"Read""#)).sessionTitle)
        XCTAssertNil(try decode(AgentFixture.claude("SessionStart")).sessionTitle, "no key")
        for value in ["null", "7", "\"\"", "\"\\u200b \""] {
            let event = try decode(AgentFixture.claude("SessionStart", extra: #""session_title":"# + value))
            XCTAssertNil(event.sessionTitle, value)
        }
        XCTAssertNil(
            try decodeCodexHook(AgentFixture.codexHook("SessionStart", extra: title)).sessionTitle,
            "Codex documents no such field"
        )
    }
}
