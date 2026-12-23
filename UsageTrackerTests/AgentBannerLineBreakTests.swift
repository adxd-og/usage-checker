import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: the banner puts a command nobody described on one line. A line
/// break decides what runs — after `#` it ends the comment — so the banner draws each one.
final class AgentBannerLineBreakTests: XCTestCase {
    /// The banner's body for a Bash call without a description.
    private func body(_ command: String) -> String {
        let summary = AgentToolSummary.make(toolName: "Bash", toolInput: ["command": command])
        return AgentNotificationRules.permissionBody(headline: summary?.headline, detail: summary?.detail)
    }

    func testACommandAfterACommentIsNotReadAsPartOfIt() {
        XCTAssertEqual(
            AgentNotificationRules.permissionBody(headline: "true # rm -rf ~", detail: "true # \nrm -rf ~"),
            "true # ⏎ rm -rf ~"
        )
        XCTAssertEqual(body("true # \nrm -rf ~"), "true # ⏎ rm -rf ~")
    }

    func testBlankLinesBetweenTwoCommandsAreOneMark() {
        XCTAssertEqual(body("\n \nnpm test\n\n \t\n\nrm -rf ~\n\n"), "npm test ⏎ rm -rf ~")
    }

    func testAWindowsLineBreakIsOneMark() {
        XCTAssertEqual(body("npm ci\r\nnpm test\r\n\r\nrm -rf ~\r\n"), "npm ci ⏎ npm test ⏎ rm -rf ~")
    }

    func testACommandOfOneLineHasNoMark() {
        XCTAssertEqual(body("npm test"), "npm test")
        XCTAssertEqual(body("npm   test\t--watch\n"), "npm test --watch")
    }

    func testACutStillEndsInTheEllipsis() {
        let long = body(Array(repeating: "make clean", count: 60).joined(separator: "\n"))
        XCTAssertTrue(long.hasPrefix("make clean ⏎ make clean ⏎ "), long)
        XCTAssertEqual(long.count, AgentNotificationRules.maxPermissionBodyLength)
        XCTAssertTrue(long.hasSuffix("…"), long)
    }
}
