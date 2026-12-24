import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: a tool's and a project's name come with the request too, so on the
/// banner and in the buttons' labels they can neither turn the line around nor break it.
final class AgentLegibleNamesTests: XCTestCase {
    private let sandboxOff = AgentRunMarks(sandboxOff: true)

    private func subtitle(_ tool: String) -> String {
        AgentNotificationRules.permissionSubtitle(toolName: tool, marks: sandboxOff)
    }

    private func title(_ project: String) -> String {
        AgentNotificationRules.permissionTitle(projectName: project, source: .claude)
    }

    private func label(_ project: String) -> String {
        AgentRowText.answerLabel("Allow", held: Fixture.heldRequest(summary: "npm test"), project: project)
    }

    func testAToolsNameCannotHideTheMarksAfterIt() {
        XCTAssertEqual(subtitle("Bash\u{202E}"), #"Wants to run Bash\u{202E} · Sandbox off"#)
        XCTAssertEqual(subtitle("Bash\u{3164}"), #"Wants to run Bash\u{3164} · Sandbox off"#)
        XCTAssertEqual(subtitle("Ba\nsh"), "Wants to run Ba sh · Sandbox off")
        XCTAssertEqual(subtitle("Ba\r\nsh\tit"), "Wants to run Ba sh it · Sandbox off")
    }

    func testAToolsNameIsOneLegibleLineInTheButtonsLabel() {
        func call(_ tool: String) -> String {
            AgentRowText.heldCall(Fixture.heldRequest(tool: tool, summary: "npm test"))
        }
        XCTAssertEqual(call("Ba\nsh"), "Ba sh: npm test")
        XCTAssertEqual(call("Ba\r\nsh\tit"), "Ba sh it: npm test")
        XCTAssertEqual(call("Bash\u{202E}"), #"Bash\u{202E}: npm test"#)
    }

    func testAnMCPServersNameIsWrittenOutToo() {
        XCTAssertEqual(subtitle("mcp__no\u{202E}tion__fetch"), #"Wants to use No\u{202E}tion · Sandbox off"#)
        XCTAssertEqual(subtitle("mcp__no\ntion__fetch"), "Wants to use No tion · Sandbox off")
    }

    func testAProjectsNameIsOneLegibleLineInTheTitle() {
        XCTAssertEqual(title("al\u{202E}pha"), #"al\u{202E}pha · Claude Code"#)
        XCTAssertEqual(title("al\npha"), "al pha · Claude Code")
        XCTAssertEqual(title("al\r\npha\tone"), "al pha one · Claude Code")
    }

    func testAProjectsNameIsOneLegibleLineInTheButtonsLabel() {
        XCTAssertEqual(label("al\u{202E}pha"), #"Allow Bash: npm test, in al\u{202E}pha"#)
        XCTAssertEqual(label("al\npha"), "Allow Bash: npm test, in al pha")
    }

    func testAnOrdinaryNameReadsAsItIs() {
        for name in ["Usage tracker", "orion_gate-2", "проект", "👩‍💻 ❤️"] {
            XCTAssertEqual(title(name), "\(name) · Claude Code")
            XCTAssertEqual(label(name), "Allow Bash: npm test, in \(name)")
            XCTAssertEqual(subtitle(name), "Wants to run \(name) · Sandbox off")
        }
    }

    /// The rule every surface that names a project goes through. An ordinary name, the folder's or
    /// one you gave it, stays as it is.
    func testAProjectsNameIsWrittenByOneRule() {
        XCTAssertEqual(AgentToolSummary.shownProject("al\u{202E}pha\none"), #"al\u{202E}pha one"#)
        XCTAssertEqual(AgentToolSummary.shownProject("\u{200D}"), #"\u{200D}"#)
        for name in ["Usage tracker", "résumé-site", "проект", "Orion Gate / mobile"] {
            XCTAssertEqual(ProjectAliasRules.cleaned(name), name)
            XCTAssertEqual(AgentToolSummary.shownProject(name), name)
        }
    }

    // MARK: Whatever follows the break

    /// Foundation's search takes a break and the mark after it for one character. After the space
    /// a selector or a joiner has nothing to shape, and is written out.
    func testABreakIsOneSpaceWhateverFollowsIt() {
        let marks: [(after: Unicode.Scalar, shown: String)] = [
            ("\u{301}", "\u{301}"), ("\u{FE0F}", #"\u{FE0F}"#), ("\u{200C}", #"\u{200C}"#),
        ]
        for (after, shown) in marks {
            for broken in ["\r\n", "\n", "\r", "\t"] {
                let name = AgentToolSummary.legibleName("al\(broken)\(after)pha")
                XCTAssertEqual(
                    Array(name.unicodeScalars), Array("al \(shown)pha".unicodeScalars),
                    "\(broken.debugDescription) and U+\(String(after.value, radix: 16)): \(name.debugDescription)"
                )
            }
        }
        XCTAssertEqual(AgentToolSummary.legibleName("a\r\r\n\n\tb"), "a    b", "each break is a space of its own")
    }

    // MARK: A joiner or a selector in a name

    /// Between two Latin letters it shapes nothing, and the name read as another tool's.
    func testAJoinerOrASelectorWithNothingToShapeIsWrittenOutInAName() {
        XCTAssertEqual(AgentToolSummary.legibleName("Ba\u{200D}sh"), #"Ba\u{200D}sh"#)
        XCTAssertEqual(AgentNotificationRules.permissionSubtitle(toolName: "Bash\u{FE0F}"), #"Wants to run Bash\u{FE0F}"#)
        XCTAssertEqual(
            AgentNotificationRules.permissionTitle(projectName: "al\u{200C}pha", source: .claude), #"al\u{200C}pha · Claude Code"#
        )
        XCTAssertEqual(AgentToolSummary.legibleName("кофе ❤\u{FE0F}"), "кофе ❤\u{FE0F}", "an emoji keeps its selector")
    }

    // MARK: A headline made of names

    private func held(_ tool: String, _ input: [String: Any]) -> PendingPermission {
        let summary = AgentToolSummary.make(toolName: tool, toolInput: input)
        return Fixture.heldRequest(
            tool: tool, summary: summary?.headline, detail: summary?.detail,
            described: summary?.headlineIsDescription ?? false
        )
    }

    func testTheRowsSummaryOfADescribedCallNamesItsToolOnOneLine() {
        let look = AgentRowText.heldLook(of: held("Some\nthing\tNew", ["description": "Warm the cache"]))
        XCTAssertEqual(look.summary, "Some thing New: “Warm the cache”")
        XCTAssertEqual(look.spokenSummary, "Some thing New, in its own words, Warm the cache")
    }

    func testAnMCPCallsHeadlineIsOneLineInTheRowsSummaryAndInTheButtonsLabel() {
        let request = held("mcp__no\ntion__fe\ttch", ["a": 1])
        let look = AgentRowText.heldLook(of: request)
        XCTAssertEqual(look.summary, "No tion: fe tch")
        XCTAssertEqual(look.spokenSummary, "No tion: fe tch")
        XCTAssertEqual(look.excerpt, #"{"a":1}"#)
        XCTAssertEqual(AgentRowText.answerLabel("Allow", held: request, project: "alpha"), "Allow No tion: fe tch, in alpha")
    }

    /// The excerpt draws three lines, and this headline is all there is to run.
    func testAHeadlineThatIsAllThereIsToRunKeepsItsLinesInTheExcerpt() {
        let look = AgentRowText.heldLook(of: held("mcp__no\ntion__fetch", [:]))
        XCTAssertEqual(look.excerpt, "No\ntion: fetch")
        XCTAssertEqual(look.summary, "Wants to use No tion")
    }

    /// Thirty tabs are drawn wider than the row's three lines: joined, both ends of the name show.
    func testAHeadlineThatIsAllThereIsToRunHasItsRunsOfBlanksJoinedInTheExcerpt() {
        let tabs = String(repeating: "\t", count: 30)
        let look = AgentRowText.heldLook(of: held("Edit", ["file_path": "notes.md\(tabs).env"]))
        XCTAssertEqual(look.summary, "Wants to run Edit")
        XCTAssertEqual(look.excerpt, "Edit notes.md .env")
        XCTAssertEqual(look.fullText, "Edit notes.md\(tabs).env", "as it was written")
    }

    func testAnOrdinaryHeadlineReadsAsItIs() {
        let request = held("Edit", ["file_path": "~/alpha/my  notes.md"])
        XCTAssertEqual(AgentRowText.heldLook(of: request).summary, "Edit my  notes.md")
        XCTAssertEqual(AgentRowText.heldCall(request), "Edit my  notes.md")
    }

    // MARK: A headline in the banner's body

    private func body(_ request: PendingPermission) -> String {
        AgentNotificationRules.permissionBanner(for: request, projectName: "alpha", source: .claude).body
    }

    /// The line under the headline is what runs, so a name cannot begin a line there.
    func testAFilesNameIsOneLineOfTheBannersBody() {
        XCTAssertEqual(body(held("Edit", ["file_path": "notes.md\nnpm test"])), "Edit notes.md npm test")
        XCTAssertEqual(
            body(held("Edit", ["file_path": "~/alpha/notes.md\r\nnpm\ttest"])),
            "Edit notes.md npm test\n~/alpha/notes.md\\u{D} …"
        )
        XCTAssertEqual(body(held("Edit", ["file_path": "~/alpha/my  notes.md"])), "Edit my  notes.md\n~/alpha/my notes.md")
    }

    /// A name shows a carriage return as a space, so the path under it is kept to show the return.
    func testAFilesNameThatHoldsACarriageReturnKeepsItsPathUnderIt() {
        let request = held("Edit", ["file_path": "notes\r.md"])
        XCTAssertEqual(body(request), "Edit notes .md\nnotes\\u{D}.md")
        XCTAssertEqual(AgentRowText.heldLook(of: request).summary, "Edit notes .md")
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, #"notes\u{D}.md"#)
    }

    /// Breaks among the blanks are part of the run. With the path under it a headline is no longer
    /// all there is, and keeps its blanks.
    func testAHeadlineThatIsAllThereIsToRunHasItsRunsOfBlanksJoinedInTheBodyAndTheLabel() {
        let whole = held("Edit", ["file_path": "notes.md \n\t .env"])
        XCTAssertEqual(body(whole), "Edit notes.md .env")
        XCTAssertEqual(AgentRowText.heldCall(whole), "Edit notes.md .env")
        let withPath = held("Edit", ["file_path": "~/alpha/notes.md  .env"])
        XCTAssertEqual(body(withPath), "Edit notes.md  .env\n~/alpha/notes.md .env")
        XCTAssertEqual(AgentRowText.heldCall(withPath), "Edit notes.md  .env")
    }

    func testAnMCPCallsNamesAreOneLineOfTheBannersBody() {
        XCTAssertEqual(body(held("mcp__no\ntion__fe\ttch", ["a": 1])), "No tion: fe tch\n{\"a\":1}")
        XCTAssertEqual(body(held("mcp__no\ntion__fetch", [:])), "No tion: fetch")
    }

    func testADescriptionIsOneLineOfTheBannersBody() {
        XCTAssertEqual(
            AgentNotificationRules.permissionBody(headline: "Say\n\u{301}hello", detail: "ls", isDescription: true),
            "“Say \u{301}hello”\nls"
        )
    }
}
