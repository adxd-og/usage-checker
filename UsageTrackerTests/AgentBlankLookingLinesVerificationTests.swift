import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: a command with nothing on it but lines that look empty is written
/// out on the banner and on the row, line by line, so Allow never stands under a blank body and
/// no line of what runs is left out.
final class AgentBlankLookingLinesVerificationTests: XCTestCase {
    func testACommandOfBlankLookingLinesOnlyIsWrittenOutLineByLineOnTheBannerAndTheRow() {
        let summary = AgentToolSummary.make(toolName: "Bash", toolInput: ["command": "\u{2800}\n\u{3164}"])
        let held = Fixture.heldRequest(summary: summary?.headline, detail: summary?.detail)

        let banner = AgentNotificationRules.permissionBanner(for: held, projectName: "alpha", source: .claude)

        XCTAssertEqual(banner.body, #"\u{2800} ⏎ \u{3164}"#)
        XCTAssertEqual(AgentRowText.heldLook(of: held).excerpt, "\\u{2800}\n\\u{3164}")
    }
}
