import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: a command's full text is cut at 4,096 characters, so what shows
/// nothing is taken out before the cut, and blanks cannot push a line that runs past it. A command
/// that fits is kept as it was written.
final class AgentCommandTextTests: XCTestCase {
    private let spaces = String(repeating: " ", count: 4_200)

    private func detail(_ command: String) -> String? {
        AgentToolSummary.make(toolName: "Bash", toolInput: ["command": command, "description": "Say hello"])?.detail
    }

    private func held(_ command: String, description: String? = nil) -> PendingPermission {
        var input: [String: Any] = ["command": command]
        input["description"] = description
        let summary = AgentToolSummary.make(toolName: "Bash", toolInput: input)
        return Fixture.heldRequest(
            summary: summary?.headline, detail: summary?.detail, described: summary?.headlineIsDescription ?? false
        )
    }

    private func banner(_ request: PendingPermission) -> String {
        AgentNotificationRules.permissionBanner(for: request, projectName: "alpha", source: .claude).body
    }

    // MARK: Behind the cut

    func testBlanksAfterACommentDoNotHideTheLineThatRuns() {
        let request = held("true # \(spaces)\nrm -rf ~")
        XCTAssertEqual(banner(request), "true # ⏎ rm -rf ~")
        XCTAssertEqual(AgentRowText.heldLook(of: request).summary, "Wants to run Bash")
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "true #\nrm -rf ~")
        XCTAssertEqual(AgentRowText.heldCall(request), "Bash: true #, more lines follow")
    }

    func testBlankLinesOverADescribedCommandDoNotHideIt() {
        for blank in ["\n", " \t\n"] {
            let request = held(String(repeating: blank, count: 4_200) + "rm -rf ~", description: "Say hello")
            XCTAssertEqual(banner(request), "“Say hello”\nrm -rf ~", blank.debugDescription)
            XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "rm -rf ~", blank.debugDescription)
            XCTAssertEqual(AgentRowText.heldCall(request), "Bash: rm -rf ~", blank.debugDescription)
        }
    }

    /// A line of a carriage return can run, so it is no blank line: each is shown, and the cut
    /// that falls before the command is marked.
    func testLinesOfACarriageReturnOverACommandAreShownAndTheCutIsMarked() {
        for (line, first, next) in [("\r\n", #"\u{D}"#, #"\u{D}"#), ("\t \r\n", #"\u{D}"#, #"  \u{D}"#)] {
            let request = held(String(repeating: line, count: 4_200) + "rm -rf ~", description: "Say hello")
            XCTAssertEqual(banner(request), "“Say hello”\n\(first) …", line.debugDescription)
            XCTAssertEqual(
                AgentRowText.heldLook(of: request).excerpt, "\(first)\n\(next)\n\(next) …", line.debugDescription
            )
            XCTAssertEqual(AgentRowText.heldCall(request), "Bash: \(first), more lines follow", line.debugDescription)
            XCTAssertEqual(request.detail?.hasSuffix("…"), true, line.debugDescription)
        }
    }

    func testACommandThatIsCutKeepsEveryCarriageReturn() {
        XCTAssertEqual(
            detail("echo ok\r\n\r() { rm -rf ~/x; }\r\n\(spaces)\n\r"), "echo ok\r\n\r() { rm -rf ~/x; }\r\n\r"
        )
        let kept = String(repeating: " ", count: 64)
        XCTAssertEqual(
            detail("true\n\r \t\n \r\t\n \t\r\n\(spaces)\r"), "true\n\r\n \r\n \t\r\n\(kept)\r",
            "first, in the middle and last on its line"
        )
    }

    func testARunOfBlanksInsideALineIsCutTo64() {
        let kept = String(repeating: " ", count: 64)
        XCTAssertEqual(detail("echo a\(spaces)b"), "echo a\(kept)b")
        XCTAssertEqual(detail("echo\n\(spaces)b"), "echo\n\(kept)b", "an indent too")
        XCTAssertEqual(detail("echo a\(kept)b\(spaces)c"), "echo a\(kept)b\(kept)c")
        XCTAssertEqual(detail("echo a\(kept)\tb\(spaces)c"), "echo a\(kept)b\(kept)c", "spaces and tabs are one run")
        XCTAssertEqual(AgentRowText.heldLook(of: held("echo a\(spaces)b")).excerpt, "echo a b", "one space on the row")
    }

    func testACommandLongerThanTheCutStillEndsInItsMark() throws {
        for command in [String(repeating: "x", count: 5_000), String(repeating: "make clean\n", count: 500)] {
            let text = try XCTUnwrap(detail(command))
            XCTAssertEqual(text.count, AgentToolSummary.maxDetailLength)
            XCTAssertTrue(text.hasSuffix("…"))
            XCTAssertEqual(text.dropLast(), command.prefix(AgentToolSummary.maxDetailLength - 1))
        }
    }

    // MARK: What is taken out

    func testOnlyWhatShowsNothingIsTakenOut() {
        XCTAssertEqual(
            detail("  one  \r\n \t\r\n\r\n  two\t \n\nthree \t\n\(spaces)"), "  one  \r\n \t\r\n\r\n  two\nthree",
            "a carriage return is the last character of its line, and the blanks before it are inside the line"
        )
        XCTAssertEqual(detail("a\r\n\u{301}b\n\(spaces)"), "a\r\n\u{301}b", "a break before a combining mark")
        XCTAssertEqual(detail("\(spaces)\na\rb\r"), "a\rb\r", "a carriage return with no line feed is seen")
    }

    // MARK: A command that fits

    func testACommandThatFitsIsKeptAsItWasWritten() {
        let gap = String(repeating: " ", count: 100)
        for command in ["  one  \r\n \t\r\n\r\n  two\t \n\nthree \t", "\n\necho a\(gap)b\n", "cat <<''\ntext\n\nls"] {
            XCTAssertEqual(detail(command), command)
        }
        let request = held("one\n\ntwo \n", description: "Say hello")
        XCTAssertEqual(AgentRowText.heldLook(of: request).fullText, "one\n\ntwo \n")
        let patch = "*** Begin Patch\n*** Update File: a.swift\n@@\n \n+x \n*** End Patch\n"
        XCTAssertEqual(AgentToolSummary.make(toolName: "apply_patch", toolInput: ["command": patch])?.detail, patch)
    }

    func testTheBlanksGoOnlyPastTheCut() {
        let limit = AgentToolSummary.maxDetailLength
        let fits = "ls" + String(repeating: " ", count: limit - 2)
        XCTAssertEqual(detail(fits), fits)
        XCTAssertEqual(detail(fits + " "), "ls")
    }

    /// Other spaces are a name to a shell; the blanks around them are not.
    func testAShortCommandOfOtherSpacesAmongBlanksIsWrittenOut() {
        let request = held(" \n\u{3000}\r\n \t\n\u{A0} \n")
        XCTAssertEqual(banner(request), #"\u{3000}\u{D} ⏎ \u{A0}"#)
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "\\u{3000}\\u{D}\n\\u{A0}")
        XCTAssertNil(AgentToolSummary.make(toolName: "Bash", toolInput: ["command": " \n\t\n "]))
    }

    /// The row draws three lines: blanks inside one cannot take the next one's place.
    func testBlanksInsideALineOfAShortCommandDoNotTakeTheExcerptsRoom() {
        let spaces = String(repeating: " ", count: 4_000), run = String(repeating: " ", count: 64)
        let request = held("true #\(spaces)x\nrm -rf ~")
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "true # x\nrm -rf ~")
        XCTAssertEqual(AgentRowText.heldLook(of: request).fullText, "true #\(spaces)x\nrm -rf ~")
        XCTAssertEqual(banner(request), "true # x ⏎ rm -rf ~")

        XCTAssertEqual(AgentToolSummary.excerpt("ls\n\(spaces)rm -rf ~"), "ls\n    rm -rf ~", "an indent too")
        XCTAssertEqual(AgentToolSummary.excerpt("ls\(run)x"), "ls x")
        XCTAssertEqual(AgentToolSummary.excerpt("ls\(run)\tx"), "ls x", "spaces and tabs are one run")
        let tabs = String(repeating: "\t", count: 64)
        XCTAssertEqual(AgentToolSummary.excerpt("ls\(tabs)\t\tx\(tabs)y"), "ls x y")
    }

    /// The island's narrowest row fits about 28 characters on a line, so a run far under the 64 a
    /// cut text keeps puts the line after it on the row's fourth.
    func testARunOfBlanksIsOneSpaceInTheLinesShown() {
        let indent = String(repeating: " ", count: 28), gap = String(repeating: " ", count: 27)
        XCTAssertEqual(AgentToolSummary.excerpt("ls\n\(indent)a\nrm -rf ~"), "ls\n    a\nrm -rf ~")
        XCTAssertEqual(AgentToolSummary.excerpt("true #\(gap)x\(gap)x\nrm -rf ~"), "true # x x\nrm -rf ~")
        XCTAssertEqual(AgentToolSummary.excerpt("ls \t \nrm -rf ~\t "), "ls\nrm -rf ~", "the blanks at a line's end go")
        XCTAssertEqual(
            AgentToolSummary.leadingLines("a \t b\n\t  c  \t d\t", limit: .max), ["a b", "   c d"], "tabs and spaces are one run"
        )
    }

    func testAnIndentIsAtMostFourAndTheFirstLineHasNone() {
        XCTAssertEqual(AgentToolSummary.maxExcerptIndent, 4)
        for (indent, kept) in zip(1...6, [1, 2, 3, 4, 4, 4]) {
            XCTAssertEqual(
                AgentToolSummary.excerpt("if x\n" + String(repeating: " ", count: indent) + "y"),
                "if x\n" + String(repeating: " ", count: kept) + "y", "\(indent)"
            )
            XCTAssertEqual(
                AgentToolSummary.excerpt("if x\n" + String(repeating: "\t", count: indent) + "y"),
                "if x\n" + String(repeating: " ", count: kept) + "y", "a tab counts as one: \(indent)"
            )
        }
        XCTAssertEqual(AgentToolSummary.excerpt("\n  \t if x\n  y"), "if x\n  y")
    }

    /// The line under a description is cut with the banner at 200 characters.
    func testRunsOfBlanksInADescribedCommandAreOneSpaceOnTheBanner() {
        let run = String(repeating: " ", count: 64)
        let request = held("echo\(run)-\(run)-\(run)-; rm -rf ~", description: "Say hello")
        XCTAssertEqual(banner(request), "“Say hello”\necho - - -; rm -rf ~")
        XCTAssertEqual(AgentRowText.heldCall(request), "Bash: echo - - -; rm -rf ~")
    }

    /// A tab is drawn wider than a space: forty of them put the end of a short line on the row's
    /// seventh.
    func testATabIsNoWiderThanASpaceOnTheRow() {
        let tabs = String(repeating: "\t", count: 40)
        let request = held("ls;\(tabs)rm -rf ~")
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "ls; rm -rf ~")
        XCTAssertEqual(AgentRowText.heldLook(of: request).fullText, "ls;\(tabs)rm -rf ~", "as it was written")
        XCTAssertEqual(
            AgentRowText.answerLabel("Allow", held: request, project: "alpha"), "Allow Bash: ls; rm -rf ~, in alpha"
        )
        XCTAssertEqual(banner(request), "ls; rm -rf ~")
        XCTAssertEqual(banner(held("ls;\t\trm -rf ~", description: "Say hello")), "“Say hello”\nls; rm -rf ~")

        XCTAssertEqual(AgentToolSummary.excerpt("ls\n\t\trm -rf ~"), "ls\n  rm -rf ~", "an indent keeps a space per tab")
        XCTAssertEqual(AgentToolSummary.excerpt("ls\n\t\t\u{301}x"), "ls\n  \u{301}x", "before a combining mark too")
    }

    func testAFullTextWithATabAlwaysOpens() {
        XCTAssertEqual(AgentRowText.heldLook(of: held("ls\t-la")).fullText, "ls\t-la")
        XCTAssertEqual(AgentRowText.heldLook(of: held("\tls", description: "Say hello")).fullText, "\tls")
        XCTAssertNil(AgentRowText.heldLook(of: held("ls -la", description: "Say hello")).fullText)
    }

    /// The row's lines write a run of spaces as one, and inside quotes a run is part of a word.
    func testAFullTextWithSpacesInARowAlwaysOpens() {
        let quoted = held(#"rm -rf "my  dir""#)
        XCTAssertEqual(AgentRowText.heldLook(of: quoted).excerpt, #"rm -rf "my dir""#)
        XCTAssertEqual(AgentRowText.heldLook(of: quoted).fullText, #"rm -rf "my  dir""#)
        XCTAssertEqual(AgentRowText.heldLook(of: held("ls  -la")).fullText, "ls  -la")
        XCTAssertEqual(AgentRowText.heldLook(of: held("ls  -la", description: "Say hello")).fullText, "ls  -la")
        XCTAssertNil(AgentRowText.heldLook(of: held("ls -la -h")).fullText, "single spaces are in the lines as written")
    }

    /// No-break spaces are no blanks, and they fill the text up to the cut.
    func testAHeadlineNeverSaysMoreThanTheFullText() {
        let summary = AgentToolSummary.make(
            toolName: "Bash", toolInput: ["command": "true # \(String(repeating: "\u{A0}", count: 4_200))\nrm -rf ~"]
        )
        XCTAssertEqual(summary?.headline, "true # …")
        XCTAssertEqual(
            banner(Fixture.heldRequest(summary: summary?.headline, detail: summary?.detail)), "true # …"
        )
    }

    // MARK: Whose text it is

    func testAPatchIsACommandsTextToo() {
        let blanks = String(repeating: " \n", count: 4_200)
        let patch = "*** Begin Patch\n*** Update File: a.swift\n@@\n+x\n\(blanks)*** Delete File: b.swift\n*** End Patch"
        let summary = AgentToolSummary.make(toolName: "apply_patch", toolInput: ["command": patch])
        XCTAssertEqual(summary?.headline, "Edit a.swift +1 more")
        XCTAssertEqual(
            summary?.detail, "*** Begin Patch\n*** Update File: a.swift\n@@\n+x\n*** Delete File: b.swift\n*** End Patch"
        )
    }

    func testAPlanAPathAndAnMCPCallsArgumentsAreLeftAsTheyAre() {
        let gap = String(repeating: " ", count: 100)
        func detail(_ tool: String, _ input: [String: Any]) -> String? {
            AgentToolSummary.make(toolName: tool, toolInput: input)?.detail
        }
        XCTAssertEqual(detail("ExitPlanMode", ["plan": "# Title\n\nStep\(gap)one. \n"]), "# Title\n\nStep\(gap)one. \n")
        XCTAssertEqual(detail("Edit", ["file_path": "~/a\(gap)b/c.swift"]), "~/a\(gap)b/c.swift")
        XCTAssertEqual(detail("mcp__notion__fetch", ["q": "a\(gap)b"]), #"{"q":"a\#(gap)b"}"#)
    }
}
