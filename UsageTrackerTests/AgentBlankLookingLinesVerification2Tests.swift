import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: a line of spaces that draw nothing is written out, and "the full
/// text keeps the tab": the escapes are for what draws nothing, never for a tab beside it.
final class AgentBlankLookingLinesVerification2Tests: XCTestCase {
    func testTheFullTextKeepsATabOnALineThatIsWrittenOut() {
        let summary = AgentToolSummary.make(toolName: "Bash", toolInput: ["command": "ls\n\t\u{3000}"])
        let held = Fixture.heldRequest(summary: summary?.headline, detail: summary?.detail)

        XCTAssertEqual(AgentRowText.heldLook(of: held).fullText, "ls\n\t\\u{3000}")
    }
}
