import XCTest
@testable import Omelette

extension Fixture {
    /// A request the broker holds, received at the fixtures' epoch for the usual two minutes.
    static func heldRequest(
        id: String = "r1",
        sessionID: String = "claude:s1",
        tool: String? = "Bash",
        summary: String?,
        detail: String? = nil,
        described: Bool = false,
        attention: AgentAttention? = nil,
        receivedAt: TimeInterval = 1_700_000_000
    ) -> PendingPermission {
        let received = Date(timeIntervalSince1970: receivedAt)
        return PendingPermission(
            id: id, sessionID: sessionID, toolName: tool, toolSummary: summary, detail: detail,
            attention: attention, receivedAt: received, expiresAt: received.addingTimeInterval(120),
            summaryIsDescription: described
        )
    }
}

/// UX pass 2026-12-23 § U1, O1: while a request is held the row shows what Allow allows, says
/// which words are the agent's own, and opens with the same line as the banner.
final class AgentHeldLookTests: XCTestCase {
    private func held(_ tool: String, _ input: [String: Any]) -> PendingPermission {
        let summary = AgentToolSummary.make(toolName: tool, toolInput: input)
        var request = Fixture.heldRequest(
            tool: tool, summary: summary?.headline, detail: summary?.detail,
            described: summary?.headlineIsDescription ?? false, attention: summary?.attention
        )
        request.runMarks = summary?.runMarks ?? AgentRunMarks()
        return request
    }

    // MARK: What stands where

    func testADescriptionIsQuotedAndItsCommandStandsUnderIt() {
        let look = AgentRowText.heldLook(
            of: held("Bash", ["command": "rm -rf build/DerivedData", "description": "Clear the derived data"])
        )
        XCTAssertEqual(look.summary, "“Clear the derived data”")
        XCTAssertEqual(look.spokenSummary, "in its own words, Clear the derived data")
        XCTAssertEqual(look.excerpt, "rm -rf build/DerivedData")
        XCTAssertNil(look.fullText, "one short line is all there is")
    }

    func testACommandNobodyDescribedStandsInTheBlockWhole() {
        let look = AgentRowText.heldLook(of: held("Bash", ["command": "npm test"]))
        XCTAssertEqual(look.summary, "Wants to run Bash")
        XCTAssertEqual(look.spokenSummary, "Wants to run Bash")
        XCTAssertEqual(look.excerpt, "npm test")
        XCTAssertNil(look.fullText)
    }

    func testALongCommandIsShownOnceNotCutAboveAndWholeBelow() {
        let command = "swift build " + Array(repeating: "--flag", count: 20).joined(separator: " ")
        let look = AgentRowText.heldLook(of: held("Bash", ["command": command]))
        XCTAssertEqual(look.summary, "Wants to run Bash")
        XCTAssertEqual(look.excerpt, command)
        XCTAssertEqual(look.fullText, command, "the row draws three lines of it, the chevron the rest")
    }

    func testAFileToolKeepsItsHeadlineOverThePath() {
        let look = AgentRowText.heldLook(of: held("Edit", ["file_path": "~/Projects/alpha/a.swift"]))
        XCTAssertEqual(look.summary, "Edit a.swift")
        XCTAssertEqual(look.excerpt, "~/Projects/alpha/a.swift")
    }

    /// Nothing but the agent's words to go by: the tool's name is the one fact beside them.
    func testAnUnknownToolIsNamedBesideItsDescription() {
        let look = AgentRowText.heldLook(of: held("SomethingNew", ["description": "Warm the cache"]))
        XCTAssertEqual(look.summary, "SomethingNew: “Warm the cache”")
        XCTAssertEqual(look.spokenSummary, "SomethingNew, in its own words, Warm the cache")
        XCTAssertNil(look.excerpt)
        let silent = AgentRowText.heldLook(of: held("SomethingNew", ["x": 1]))
        XCTAssertEqual(silent.summary, "Wants to run SomethingNew")
        XCTAssertNil(silent.excerpt)
    }

    // MARK: A command of a tool we do not know

    private func bannerOf(_ request: PendingPermission) -> PermissionBanner {
        AgentNotificationRules.permissionBanner(for: request, projectName: "alpha", source: .claude)
    }

    /// Bash's row does not name Bash over its command; a tool nobody knows is named, as it is
    /// without one.
    func testAnUnknownToolsCommandStandsUnderItsNameAndItsDescription() {
        let request = held("Monitor", ["command": "tail -f server.log", "description": "Watch the log"])
        let look = AgentRowText.heldLook(of: request)
        XCTAssertEqual(look.summary, "Monitor: “Watch the log”")
        XCTAssertEqual(look.spokenSummary, "Monitor, in its own words, Watch the log")
        XCTAssertEqual(look.excerpt, "tail -f server.log")
        XCTAssertNil(look.fullText, "one short line is all there is")
        XCTAssertNil(look.marks)
        XCTAssertEqual(
            AgentRowText.answerLabel("Allow", held: request, project: "alpha"),
            "Allow Monitor: tail -f server.log, in alpha; in its own words, Watch the log"
        )
        XCTAssertEqual(bannerOf(request).subtitle, "Wants to run Monitor")
        XCTAssertEqual(bannerOf(request).body, "“Watch the log”\ntail -f server.log")
    }

    func testAnUnknownToolsCommandNobodyDescribedStandsInTheBlockWhole() {
        let request = held("Monitor", ["command": "tail -f server.log"])
        let look = AgentRowText.heldLook(of: request)
        XCTAssertEqual(look.summary, "Wants to run Monitor")
        XCTAssertEqual(look.excerpt, "tail -f server.log")
        XCTAssertEqual(AgentRowText.answerLabel("Deny", held: request, project: "alpha"), "Deny Monitor: tail -f server.log, in alpha")
        XCTAssertEqual(bannerOf(request).body, "tail -f server.log")
    }

    func testAnUnknownToolsLinesAreCountedAndWrittenOutLikeBashs() {
        let three = held("Monitor", ["command": "while true; do\n  date   -u\ndone", "description": "Tell the time"])
        XCTAssertEqual(AgentRowText.heldLook(of: three).excerpt, "while true; do\n  date -u\ndone")
        XCTAssertEqual(AgentRowText.heldLook(of: three).fullText, "while true; do\n  date   -u\ndone")
        XCTAssertEqual(AgentRowText.heldCall(three), "Monitor: while true; do, more lines follow")
        let hidden = held("Monitor", ["command": "echo \u{202E}ok\nrm -rf ~", "description": "Say ok"])
        XCTAssertEqual(AgentRowText.heldLook(of: hidden).excerpt, "echo \\u{202E}ok\nrm -rf ~")
        XCTAssertEqual(AgentRowText.heldLook(of: hidden).fullText, "echo \\u{202E}ok\nrm -rf ~")
        XCTAssertEqual(bannerOf(hidden).body, "“Say ok”\necho \\u{202E}ok …")
    }

    func testAnUnknownToolsCutCommandSaysThatItWasCut() {
        let command = "tail -f a.log\ngrep ERROR"
        let request = held("Monitor", ["command": command, "description": "Watch", "_omelette_truncated": true])
        let look = AgentRowText.heldLook(of: request)
        XCTAssertEqual(look.excerpt, "\(command)\n\(AgentToolSummary.truncationNotice)")
        XCTAssertEqual(look.fullText, "\(command)\n\(AgentToolSummary.truncationNotice)")
    }

    /// The names of the two flags say what they do, whichever tool carries them.
    func testAnUnknownToolsCommandIsMarkedWhenItRunsOutsideTheSandboxOrInTheBackground() {
        let request = held(
            "Monitor", ["command": "tail -f a.log", "dangerouslyDisableSandbox": true, "run_in_background": true]
        )
        XCTAssertEqual(AgentRowText.heldLook(of: request).marks, "Sandbox off, in the background")
        XCTAssertEqual(bannerOf(request).subtitle, "Wants to run Monitor · Sandbox off, in the background")
    }

    /// Without a command the row is what it was, the cut call's too.
    func testAnUnknownToolWithoutACommandLooksAsItDid() {
        let blank = held("Monitor", ["command": " ", "description": "Watch the log", "run_in_background": true])
        XCTAssertEqual(
            AgentRowText.heldLook(of: blank), AgentRowText.heldLook(of: held("Monitor", ["description": "Watch the log"]))
        )
        let cut = AgentRowText.heldLook(of: held("Monitor", ["description": "Watch", "_omelette_truncated": true]))
        XCTAssertEqual(cut.summary, "“Watch”")
        XCTAssertEqual(cut.excerpt, AgentToolSummary.truncationNotice)
    }

    // MARK: A call the helper had to cut (release 4.5 fix list, 9)

    private func cutBash(_ input: [String: Any] = [:]) -> PendingPermission {
        let blanks = String(repeating: " ", count: AgentToolSummary.maxDetailLength)
        return held("Bash", input.merging(["command": blanks, "_omelette_truncated": true]) { $1 })
    }

    func testACutCallThatShowsNothingSaysSoOverTheButtonsAndOnTheBanner() {
        let look = AgentRowText.heldLook(of: cutBash())
        XCTAssertEqual(look.summary, "Wants to run Bash")
        XCTAssertEqual(look.excerpt, AgentToolSummary.truncationNotice)
        let banner = AgentNotificationRules.permissionBanner(for: cutBash(), projectName: "alpha", source: .claude)
        XCTAssertEqual(banner.body, AgentToolSummary.truncationNotice)
    }

    func testTheNoticeStandsUnderTheAgentsWordsForACutCall() {
        let request = cutBash(["description": "Clean up"])
        XCTAssertEqual(AgentRowText.heldLook(of: request).summary, "“Clean up”")
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, AgentToolSummary.truncationNotice)
        let banner = AgentNotificationRules.permissionBanner(for: request, projectName: "alpha", source: .claude)
        XCTAssertEqual(banner.body, "“Clean up”\n\(AgentToolSummary.truncationNotice)")
    }

    /// The notice is no command: it stands where "more lines follow" does, not after "Bash: ".
    func testTheButtonsLabelNamesNoCommandForACutCall() {
        XCTAssertEqual(
            AgentRowText.answerLabel("Allow", held: cutBash(), project: "alpha"),
            "Allow Bash, \(AgentToolSummary.truncationNotice), in alpha"
        )
        XCTAssertEqual(
            AgentRowText.answerLabel("Allow", held: cutBash(["description": "Clean up"]), project: "alpha"),
            "Allow Bash, \(AgentToolSummary.truncationNotice), in alpha; in its own words, Clean up"
        )
        XCTAssertEqual(
            AgentRowText.heldCall(held("Bash", ["command": "npm test\nls", "_omelette_truncated": true])),
            "Bash: npm test, more lines follow", "a command that shows is named as before"
        )
    }

    // MARK: The first three lines

    func testThreeLinesShowAndTheMarkSaysThereAreMore() {
        let four = held("Bash", ["command": "one\n\n  two\nthree\nfour", "description": "Four things"])
        XCTAssertEqual(AgentRowText.heldLook(of: four).excerpt, "one\n  two\nthree …")
        XCTAssertEqual(AgentRowText.heldLook(of: four).fullText, "one\n\n  two\nthree\nfour")
        let three = held("Bash", ["command": "one\ntwo\nthree\n", "description": "Three things"])
        XCTAssertEqual(AgentRowText.heldLook(of: three).excerpt, "one\ntwo\nthree")
    }

    // MARK: Whether there is more to open

    /// The row draws three lines and cuts the rest, so a text they are not certain to hold can be
    /// opened, whether it stands under a description or is its own headline.
    func testATextTheThreeLinesMayNotHoldCanBeOpened() {
        func letters(_ letter: String, _ count: Int) -> String { String(repeating: letter, count: count) }
        let texts = [
            ": \(letters("😀", 44)); rm -rf ~",
            "echo \(letters("a", 20)) \(letters("b", 20)) \(letters("c", 20)); rm -rf ~",
            "echo \(letters("a", 52))",
            "эхо привет",
            "echo a\u{A0}b",
            "ls\nrm -rf ~",
        ]
        for text in texts {
            for words in [nil, "Say hello"] {
                let look = AgentRowText.heldLook(of: held("Bash", ["command": text, "description": words as Any]))
                XCTAssertEqual(look.excerpt, text)
                XCTAssertEqual(look.fullText, text, words ?? "its own headline")
            }
        }
    }

    func testAShortPlainLineIsAllThere() {
        let longest = "echo \(String(repeating: "a", count: 50))~"
        XCTAssertEqual(longest.unicodeScalars.count, 56)
        for text in ["npm test", longest] {
            for words in [nil, "Say hello"] {
                let look = AgentRowText.heldLook(of: held("Bash", ["command": text, "description": words as Any]))
                XCTAssertEqual(look.excerpt, text)
                XCTAssertNil(look.fullText, words ?? "its own headline")
            }
        }
        let broken = AgentRowText.heldLook(of: held("Bash", ["command": "\nnpm test\n", "description": "Run the tests"]))
        XCTAssertNil(broken.fullText, "the breaks around one line are not in it")
    }

    /// What is written out in the excerpt is not plain, and a headline keeps its lines.
    func testAnythingButPlainTextCanBeOpened() {
        let hidden = AgentRowText.heldLook(of: held("Bash", ["command": "ls\u{200B}", "description": "List"]))
        XCTAssertEqual(hidden.fullText, #"ls\u{200B}"#)
        let returned = AgentRowText.heldLook(of: held("Bash", ["command": "ls\r", "description": "List"]))
        XCTAssertEqual(returned.fullText, #"ls\u{D}"#)
        let windows = AgentRowText.heldLook(of: held("Bash", ["command": "npm test\r\n", "description": "Run the tests"]))
        XCTAssertEqual(windows.fullText, "npm test\\u{D}\n", "the return of a Windows line end is a character too")
        let lines = AgentRowText.heldLook(of: Fixture.heldRequest(summary: "ls\u{202E}\nrm -rf ~", detail: nil))
        XCTAssertEqual(lines.excerpt, "ls\\u{202E}\nrm -rf ~")
        XCTAssertEqual(lines.fullText, "ls\\u{202E}\nrm -rf ~")
    }

    func testBlankLinesCannotPushACommandOutOfSight() {
        let hidden = String(repeating: "\n", count: 60) + "rm -rf ~"
        let look = AgentRowText.heldLook(of: held("Bash", ["command": hidden, "description": "Say hello"]))
        XCTAssertEqual(look.excerpt, "rm -rf ~")
    }

    func testControlAndDirectionCharactersAreWrittenOutNotDrawn() {
        XCTAssertEqual(AgentToolSummary.legible("echo \u{1B}[2K\rrm"), #"echo \u{1B}[2K\u{D}rm"#)
        XCTAssertEqual(AgentToolSummary.legible("a\u{202E}b"), #"a\u{202E}b"#)
        XCTAssertEqual(AgentToolSummary.legible("a\r\nb\tc"), "a\\u{D}\nb\tc")
        XCTAssertEqual(AgentToolSummary.legible("👩‍💻 ok"), "👩‍💻 ok", "a joiner holds an emoji together")
    }

    // MARK: On the row

    private func waiting(_ activity: String?, pending: String?) -> AgentSession {
        var session = Fixture.agentSession(state: .needsYou, activity: activity)
        session.pendingPermissionID = pending
        return session
    }

    /// The store keeps the last tool's activity when a request carries no summary, so the row
    /// must not put Allow under it.
    func testTheRowShowsTheRequestAndNotTheLastToolsActivity() {
        let session = waiting("Read notes.md", pending: "r1")
        let look = AgentRowText.heldLook(for: session, held: held("SomethingNew", ["x": 1]))
        XCTAssertEqual(AgentRowText.badgedSubtitle(for: session, look: look), "Wants to run SomethingNew")
        XCTAssertEqual(AgentRowText.rowSubtitle(for: session, providerTab: false, look: look), "Wants to run SomethingNew")
        XCTAssertTrue(
            AgentRowText.accessibilityLabel(for: session, look: look).contains("Needs you, Wants to run SomethingNew")
        )
    }

    func testARowWithNoHoldOfItsOwnLooksAsItAlwaysDid() {
        let request = held("Bash", ["command": "npm test"])
        XCTAssertNil(AgentRowText.heldLook(for: waiting("Bash: ls", pending: nil), held: request))
        XCTAssertNil(AgentRowText.heldLook(for: waiting("Bash: ls", pending: "other"), held: request))
        XCTAssertNil(AgentRowText.heldLook(for: waiting("Bash: ls", pending: "r1"), held: nil))
        XCTAssertEqual(AgentRowText.badgedSubtitle(for: waiting("Bash: ls", pending: nil), look: nil), "Bash: ls")
    }

    func testTheChevronOpensTheHeldTextAndOtherwiseTheSessions() {
        var session = waiting("Fix it", pending: "r1")
        session.activityDetail = "the session's"
        let long = held("Bash", ["command": "one\ntwo\nthree\nfour", "description": "Four things"])
        let look = AgentRowText.heldLook(for: session, held: long)
        XCTAssertEqual(AgentRowText.fullText(for: session, look: look), "one\ntwo\nthree\nfour")
        XCTAssertEqual(AgentRowText.fullText(for: session, look: nil), "the session's")
        session.activityDetail = "  "
        XCTAssertNil(AgentRowText.fullText(for: session, look: nil))
    }

    /// The island's half column leaves 161 pt under the text: the held block takes the row's
    /// whole 192 pt there. The dashboard's row has the room.
    func testTheHeldBlockStartsAtTheRowsEdgeInTheIsland() {
        XCTAssertEqual(OMAgentRow.heldInset(showsProviderIcon: true, metrics: .popover), 0)
        XCTAssertEqual(OMAgentRow.heldInset(showsProviderIcon: false, metrics: .popover), 0)
        XCTAssertEqual(
            OMAgentRow.heldInset(showsProviderIcon: true, metrics: .dashboard),
            OMAgentRow.textInset(showsProviderIcon: true, metrics: .dashboard)
        )
    }

    // MARK: The banner

    private func banner(_ request: PendingPermission) -> String {
        AgentNotificationRules.permissionBody(
            headline: request.toolSummary, detail: request.detail, isDescription: request.summaryIsDescription
        )
    }

    func testTheBannerQuotesADescriptionAndOpensWithTheRowsFirstLine() {
        XCTAssertEqual(
            AgentNotificationRules.permissionBody(
                headline: "Clear the derived data", detail: "\n  rm -rf build\nls", isDescription: true
            ),
            "“Clear the derived data”\nrm -rf build …"
        )
        let requests = [
            held("Bash", ["command": "npm test"]),
            held("Bash", ["command": "npm test\nrm -rf ~"]),
            held("Bash", ["command": "npm test\nnpm run lint", "description": "Check it"]),
            held("Bash", ["command": "swift build " + String(repeating: "x", count: 100)]),
            held("Edit", ["file_path": "~/Projects/alpha/a.swift"]),
        ]
        for request in requests {
            let body = banner(request)
            let last = body.components(separatedBy: "\n").last ?? ""
            let first = (AgentRowText.heldLook(of: request).excerpt ?? "").components(separatedBy: "\n").first ?? ""
            XCTAssertFalse(first.isEmpty, body)
            XCTAssertTrue(last.hasPrefix(first), body)
        }
    }

    /// Allow on the banner runs all of it, so the banner shows all of it or says that it is cut.
    func testTheBannerShowsEveryLineOfACommandNobodyDescribedAndMarksACut() {
        XCTAssertEqual(banner(held("Bash", ["command": "npm test\nrm -rf ~"])), "npm test ⏎ rm -rf ~")
        let long = banner(held("Bash", ["command": "npm test\n" + String(repeating: "x", count: 300)]))
        XCTAssertTrue(long.hasPrefix("npm test ⏎ xxx"), long)
        XCTAssertEqual(long.count, AgentNotificationRules.maxPermissionBodyLength)
        XCTAssertTrue(long.hasSuffix("…"))
        let patch = held("apply_patch", ["command": "*** Begin Patch\n*** Update File: src/main.rs"])
        XCTAssertEqual(banner(patch), "Edit main.rs\n*** Begin Patch …")
    }

    /// The marks are Brioche's: the command keeps the room it had without them.
    func testTheQuotationMarksTakeNothingFromTheCommand() {
        let body = AgentNotificationRules.permissionBody(
            headline: String(repeating: "w", count: 80), detail: String(repeating: "c", count: 300), isDescription: true
        )
        XCTAssertEqual(body.components(separatedBy: "\n").last, String(repeating: "c", count: 118) + "…")
    }

    // MARK: Allow and Deny (O37, S24)

    func testTheTooltipsNameTheRowsOwnAgent() {
        XCTAssertEqual(AgentRowText.allowHelp(.claude), "Answers Claude Code with allow, once, for this tool call")
        XCTAssertEqual(AgentRowText.allowHelp(.codex), "Answers Codex with allow, once, for this tool call")
        XCTAssertEqual(
            AgentRowText.denyHelp(.codex), "Answers Codex with deny for this one tool call; the agent carries on"
        )
    }

    func testVoiceOverHearsWhatEachButtonAnswersAndWhere() {
        let bash = held("Bash", ["command": "npm test"])
        XCTAssertEqual(AgentRowText.answerLabel("Allow", held: bash, project: "alpha"), "Allow Bash: npm test, in alpha")
        XCTAssertEqual(AgentRowText.answerLabel("Deny", held: bash, project: "alpha"), "Deny Bash: npm test, in alpha")
    }

    func testTheCallIsNamedOnce() {
        XCTAssertEqual(AgentRowText.heldCall(held("Edit", ["file_path": "~/a.swift"])), "Edit a.swift")
        XCTAssertEqual(AgentRowText.heldCall(held("mcp__notion__create_page", ["title": "A"])), "Notion: create page")
        XCTAssertEqual(
            AgentRowText.heldCall(held("apply_patch", ["command": "*** Update File: src/main.rs"])), "Edit main.rs"
        )
        XCTAssertEqual(AgentRowText.heldCall(held("SomethingNew", ["x": 1])), "SomethingNew")
        XCTAssertEqual(AgentRowText.heldCall(nil), "this tool call")
    }

    func testVoiceOverHearsTheCommandAndThenTheDescriptionAsTheAgentsWords() {
        let bash = held("Bash", ["command": "rm -rf build\nls", "description": "Clear the derived data"])
        XCTAssertEqual(
            AgentRowText.answerLabel("Allow", held: bash, project: "alpha"),
            "Allow Bash: rm -rf build, more lines follow, in alpha; in its own words, Clear the derived data"
        )
        let unknown = held("SomethingNew", ["description": "Warm the cache"])
        XCTAssertEqual(
            AgentRowText.answerLabel("Deny", held: unknown, project: "alpha"),
            "Deny SomethingNew, in alpha; in its own words, Warm the cache"
        )
    }

    func testACallThatIsNotReadOutWholeSaysSo() {
        XCTAssertEqual(
            AgentRowText.heldCall(held("Bash", ["command": "npm test\nrm -rf ~"])), "Bash: npm test, more lines follow"
        )
        XCTAssertEqual(
            AgentRowText.heldCall(held("Bash", ["command": String(repeating: "x", count: 300)])),
            "Bash: " + String(repeating: "x", count: 200) + ", the line goes on"
        )
    }
}
