import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, the third fix round's ruling on the trim: a detail keeps its carriage
/// returns, "a name's trim also takes CR". A tool's name comes from the agent's payload as it was
/// sent, so a return around it goes, and a name of returns alone is no name.
final class AgentToolNameReturnVerificationTests: XCTestCase {
    func testAToolsNameLosesTheCarriageReturnsAroundItOnTheBanner() {
        for (name, subtitle) in [
            ("Bash\r", "Wants to run Bash"), ("\r\nBash", "Wants to run Bash"), ("\r", "Wants to run a tool"),
        ] {
            let held = Fixture.heldRequest(tool: name, summary: "npm test")

            let banner = AgentNotificationRules.permissionBanner(for: held, projectName: "alpha", source: .claude)

            XCTAssertEqual(banner.subtitle, subtitle, name.debugDescription)
        }
    }
}
