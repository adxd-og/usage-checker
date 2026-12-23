import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: "blanks cannot push text out of the shown lines or behind the
/// cut". A described command's line stands under the description on the banner, which is cut at
/// 200 characters, and it keeps runs of up to 64 blanks each, so a few runs fill the banner and
/// the command after them is not on it. A command nobody described has its runs joined to one.
final class AgentBannerBlankRunVerificationTests: XCTestCase {
    func testRunsOfBlanksInADescribedCommandDoNotPushItsEndOffTheBanner() {
        let run = String(repeating: " ", count: 64)
        let command = "echo" + (run + "-") + (run + "-") + (run + "-") + "; rm -rf ~"
        let summary = AgentToolSummary.make(
            toolName: "Bash", toolInput: ["command": command, "description": "Say hello"]
        )
        let held = Fixture.heldRequest(summary: summary?.headline, detail: summary?.detail, described: true)

        let banner = AgentNotificationRules.permissionBanner(for: held, projectName: "alpha", source: .claude).body

        XCTAssertTrue(banner.contains("rm -rf ~"), banner)
    }
}
