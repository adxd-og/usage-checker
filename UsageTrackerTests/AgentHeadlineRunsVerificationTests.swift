import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: "the banner and the row show the same first line". The third fix
/// round's ruling on blanks: in the row's lines, on the banner and in the buttons' label a run of
/// spaces and tabs is one space, and the headline that is all there is to run goes by the same
/// rule.
final class AgentHeadlineRunsVerificationTests: XCTestCase {
    func testTheBannerAndTheButtonsReadAHeadlineThatIsAllThereIsToRunAsTheRowDoes() {
        let summary = AgentToolSummary.make(toolName: "Edit", toolInput: ["file_path": "notes.md\t \t.env"])
        let request = Fixture.heldRequest(tool: "Edit", summary: summary?.headline, detail: summary?.detail)
        XCTAssertNil(request.detail, "a bare file name: the headline is all there is")
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "Edit notes.md .env")

        let banner = AgentNotificationRules.permissionBanner(for: request, projectName: "alpha", source: .claude)

        XCTAssertEqual(banner.body, "Edit notes.md .env")
        XCTAssertEqual(AgentRowText.heldCall(request), "Edit notes.md .env")
    }
}
