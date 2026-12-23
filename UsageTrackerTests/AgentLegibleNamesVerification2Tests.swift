import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: a tool's name is trimmed of spaces, tabs and line breaks only, so
/// a character that draws nothing at its end is written out beside Allow and not quietly dropped.
final class AgentLegibleNamesVerification2Tests: XCTestCase {
    func testAZeroWidthSpaceAtTheEndOfAToolsNameIsWrittenOutOnTheBanner() {
        for (name, written) in [("Bash\u{200B}", #"Bash\u{200B}"#), ("\u{200B}", #"\u{200B}"#)] {
            let held = Fixture.heldRequest(tool: name, summary: "npm test")

            let banner = AgentNotificationRules.permissionBanner(for: held, projectName: "alpha", source: .claude)

            XCTAssertEqual(banner.subtitle, "Wants to run \(written)", name.debugDescription)
        }
    }
}
