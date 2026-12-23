import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1, "the row shows what Allow allows", and the rule written on
/// `AgentToolSummary.leadingLines`: two characters may go unseen, U+0020 and the tab; every
/// other character is drawn or written out as its escape.
///
/// Apple's fonts draw nothing for a few private-use code points, not even an advance. Measured
/// with Core Text on macOS 27: "rm -rf bu", one of those below, "ild" is pixel for pixel
/// "rm -rf build" in the row's 11 pt monospaced font and in the 13 pt system font. A shell takes
/// each as part of a word, so it names another path, or a function of its own.
final class AgentInklessCharacterVerificationTests: XCTestCase {
    private func held(_ command: String) -> PendingPermission {
        let summary = AgentToolSummary.make(toolName: "Bash", toolInput: ["command": command])
        return Fixture.heldRequest(summary: summary?.headline, detail: summary?.detail)
    }

    private func banner(_ request: PendingPermission) -> String {
        AgentNotificationRules.permissionBanner(for: request, projectName: "alpha", source: .claude).body
    }

    func testACharacterNoFontDrawsInsideAWordIsWrittenOutWhereAllowIs() {
        for value: UInt32 in [0xF850, 0xF85F, 0xF862, 0xF866, 0xF86B] {
            guard let scalar = Unicode.Scalar(value) else { return XCTFail() }
            let name = String(value, radix: 16, uppercase: true)
            let request = held("rm -rf bu\(Character(scalar))ild")
            let shown = "rm -rf bu\\u{\(name)}ild"

            let look = AgentRowText.heldLook(of: request)
            XCTAssertEqual(look.excerpt, shown, name)
            XCTAssertEqual(look.fullText, shown, name)
            XCTAssertEqual(banner(request), shown, name)
            XCTAssertEqual(AgentRowText.heldCall(request), "Bash: \(shown)", name)
        }
    }

    /// The third line calls the function the second one defines, and it looks empty.
    func testALineOfSuchACharacterAloneIsNotDrawnEmpty() {
        let request = held("echo ok\n\u{F85F}() { rm -rf ~/x; }\n\u{F85F}")

        XCTAssertEqual(
            AgentRowText.heldLook(of: request).excerpt, "echo ok\n\\u{F85F}() { rm -rf ~/x; }\n\\u{F85F}"
        )
        XCTAssertEqual(banner(request), #"echo ok ⏎ \u{F85F}() { rm -rf ~/x; } ⏎ \u{F85F}"#)
    }
}
