import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: "a line is left out only when it is blank", "blank means U+0020
/// and tab only", "no character but a space or a tab goes unseen". A carriage return with no line
/// feed is neither: bash and zsh take it as part of a word, so a function can be named by one and
/// a line holding only one calls it.
final class AgentCarriageReturnVerificationTests: XCTestCase {
    private func held(_ command: String) -> PendingPermission {
        let summary = AgentToolSummary.make(toolName: "Bash", toolInput: ["command": command])
        return Fixture.heldRequest(summary: summary?.headline, detail: summary?.detail)
    }

    private func banner(_ request: PendingPermission) -> String {
        AgentNotificationRules.permissionBanner(for: request, projectName: "alpha", source: .claude).body
    }

    func testALineHoldingOnlyACarriageReturnIsShownAfterTheFunctionItCalls() {
        let request = held("echo ok\n\r() { rm -rf ~/x; }\n\r")

        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "echo ok\n\\u{D}() { rm -rf ~/x; }\n\\u{D}")
        XCTAssertEqual(banner(request), #"echo ok ⏎ \u{D}() { rm -rf ~/x; } ⏎ \u{D}"#)
    }

    func testTheCallByCarriageReturnStaysInTheTextOfACommandThatIsCut() {
        let blanks = String(repeating: " ", count: 4_200)
        let request = held("echo ok\n\r() { rm -rf ~/x; }\n\(blanks)\n\r")

        XCTAssertEqual(banner(request), #"echo ok ⏎ \u{D}() { rm -rf ~/x; } ⏎ \u{D}"#)
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "echo ok\n\\u{D}() { rm -rf ~/x; }\n\\u{D}")
    }

    func testAFunctionNamedAndCalledByCarriageReturnsAloneIsNotShownAsABareDefinition() {
        let request = held("\r() { rm -rf ~/x; }\n\r")

        XCTAssertTrue(banner(request).hasPrefix(#"\u{D}() { rm -rf ~/x; }"#), banner(request))
        XCTAssertTrue(banner(request).hasSuffix(#"⏎ \u{D}"#), banner(request))
    }

    /// `rm -rf build` and a carriage return removes another path than `rm -rf build` does.
    func testACarriageReturnAtTheEndOfACommandIsSeen() {
        let request = held("rm -rf build\r")

        XCTAssertEqual(banner(request), #"rm -rf build\u{D}"#)
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, #"rm -rf build\u{D}"#)
    }
}
