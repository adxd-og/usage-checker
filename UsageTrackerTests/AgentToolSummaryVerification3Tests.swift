import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: the second fix round changed which whitespace is trimmed around
/// a headline and its text. An ordinary command with a line break around it still reads as the
/// command alone: no full text that only repeats the row's line.
final class AgentToolSummaryVerification3Tests: XCTestCase {
    func testACommandWithLineBreaksAroundItHasNoTextThatRepeatsItsHeadline() {
        for command in ["npm test\n", "\nnpm test", "\n\n  npm test \t\n"] {
            let summary = AgentToolSummary.make(toolName: "Bash", toolInput: ["command": command])

            XCTAssertEqual(summary?.headline, "npm test", command.debugDescription)
            XCTAssertNil(summary?.detail, command.debugDescription)
        }
    }
}
