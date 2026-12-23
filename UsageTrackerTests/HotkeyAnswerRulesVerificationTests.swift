import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F7: what a key answered is shown under the notch in the row's words
/// and label. A folder's name, a chat's name and a command are not Brioche's and can hold anything.
final class HotkeyAnswerRulesVerificationTests: XCTestCase {
    func testAFolderNameAChatNameAndACommandThatHideScalarsAreWrittenOutOnTheStripAndToVoiceOver() {
        let command = "echo \u{202E}safe\nrm -rf build"
        let request = Fixture.heldRequest(summary: "echo \u{202E}safe", detail: command)
        let line = HotkeyAnswerRules.line(
            .allowed, request: request, project: "al\u{202E}pha\nbeta", name: "x\u{200B}y"
        )
        XCTAssertEqual(line.title, "Allowed · al\\u{202E}pha beta · x\\u{200B}y")
        for text in [line.title, line.text, line.spoken] {
            XCTAssertFalse(
                text.unicodeScalars.contains { $0 == "\u{202E}" || $0 == "\u{200B}" || $0 == "\n" }, text
            )
        }
        XCTAssertTrue(line.text.contains("\\u{202E}"), line.text)
        XCTAssertTrue(line.spoken.hasSuffix("in al\\u{202E}pha beta · x\\u{200B}y"), line.spoken)
    }

    /// A full-screen space on a notched Mac: no menu bar, and the visible frame reaches the top edge.
    /// The strip still hangs under the camera housing, never behind it.
    func testWithTheMenuBarAwayOnANotchedDisplayTheStripStillHangsUnderTheNotch() throws {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        var screen = IslandScreen(
            id: 1, frame: frame, visibleFrame: frame, safeAreaTop: 32,
            auxiliaryLeftWidth: 663.5, auxiliaryRightWidth: 663.5
        )
        screen.measuredMenuBarHeight = 0
        let notch = try XCTUnwrap(screen.notchRect)
        let strip = HotkeyAnswerRules.frame(size: CGSize(width: 200, height: 50), on: screen)
        XCTAssertEqual(strip.maxY, notch.minY - HotkeyAnswerRules.gap)
    }
}
