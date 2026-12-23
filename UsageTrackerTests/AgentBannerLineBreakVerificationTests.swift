import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: the banner marks where a command nobody described breaks a line,
/// whatever the command begins with. A zero-width space before the first word changes nothing
/// about the lines that run after it.
final class AgentBannerLineBreakVerificationTests: XCTestCase {
    func testACommandThatStartsWithAZeroWidthSpaceStillShowsWhereItBreaks() {
        for command in ["\u{200B}true # \nrm -rf ~", "  \u{200B}true # \nrm -rf ~"] {
            let summary = AgentToolSummary.make(toolName: "Bash", toolInput: ["command": command])
            let held = Fixture.heldRequest(summary: summary?.headline, detail: summary?.detail)

            let banner = AgentNotificationRules.permissionBanner(for: held, projectName: "alpha", source: .claude)

            XCTAssertEqual(banner.body, #"\u{200B}true # ⏎ rm -rf ~"#, command.debugDescription)
        }
    }
}
