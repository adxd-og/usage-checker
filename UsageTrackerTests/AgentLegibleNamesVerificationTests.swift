import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: the names beside Allow are one line on the banner and in the
/// buttons' labels, a new line or a tab becoming a space. Both come from the hook's payload, so
/// they can be anything a JSON string can.
final class AgentLegibleNamesVerificationTests: XCTestCase {
    private func assertOneLine(_ text: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let breaks = text.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || $0 == "\r" }
        XCTAssertTrue(breaks.isEmpty, "\(name): \(text.debugDescription)", file: file, line: line)
    }

    /// A combining mark, a variation selector or a non-joiner after the break makes one cluster
    /// of the two for Foundation's search.
    func testANewLineOrATabBeforeACombiningMarkIsStillASpaceBesideAllow() {
        for after in ["\u{301}", "\u{FE0F}", "\u{200C}"] {
            for broken in ["\n", "\r\n", "\t"] {
                let name = "al\(broken)\(after)pha"
                let held = Fixture.heldRequest(tool: name, summary: "npm test")
                assertOneLine(
                    AgentNotificationRules.permissionSubtitle(toolName: name, marks: AgentRunMarks(sandboxOff: true)),
                    "banner subtitle"
                )
                assertOneLine(
                    AgentNotificationRules.permissionTitle(projectName: name, source: .claude), "banner title"
                )
                assertOneLine(AgentRowText.answerLabel("Allow", held: held, project: name), "Allow's label")
                assertOneLine(AgentRowText.heldCall(held), "the call in the label")
            }
        }
    }

    /// An MCP call's headline is made of the server's and the tool's names, so they reach the
    /// buttons' labels through it too.
    func testAnMCPCallsServerAndToolNamesAreOneLineInTheButtonsLabels() throws {
        let payload = AgentFixture.claude(
            "PermissionRequest", extra: #""tool_name":"mcp__no\ntion__fe\ttch","tool_input":{"a":1}"#
        )
        let event = try AgentEventDecoder.decode(
            AgentFixture.envelope(payload: payload, requestID: AgentFixture.requestID)
        )
        let held = Fixture.heldRequest(
            tool: event.toolName, summary: event.toolSummary, detail: event.toolDetail,
            described: event.toolSummaryIsDescription
        )
        XCTAssertEqual(held.toolName, "mcp__no\ntion__fe\ttch", "the names arrive as they were sent")

        assertOneLine(AgentRowText.answerLabel("Allow", held: held, project: "alpha"), "Allow's label")
        assertOneLine(AgentRowText.answerLabel("Deny", held: held, project: "alpha"), "Deny's label")
        assertOneLine(AgentRowText.heldCall(held), "the call in the label")
    }
}
