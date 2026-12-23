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
}
