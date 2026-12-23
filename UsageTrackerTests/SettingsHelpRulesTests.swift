import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, S36: help that lived only in a tooltip was found by accident and
/// out of the keyboard's reach.
final class SettingsHelpRulesTests: XCTestCase {
    func testOnlyARowWithHelpHasTheButton() {
        XCTAssertEqual(SettingsHelpRules.text("Fires in the last 15 minutes."), "Fires in the last 15 minutes.")
        XCTAssertNil(SettingsHelpRules.text(nil))
        XCTAssertNil(SettingsHelpRules.text("  "))
    }

    func testVoiceOverHearsWhichRowTheButtonExplains() {
        XCTAssertEqual(SettingsHelpRules.label("Status line"), "About Status line")
    }

    /// § U3, S36: "an installer's row offers its preview there" — built when it is asked for.
    func testAnInstallersPreviewIsItsTitleAndTheTextEnableWouldWrite() {
        var builds = 0
        let preview = SettingsPreview(title: CommandLineSettingsText.statusLinePreviewTitle, text: { builds += 1; return "{}" })
        XCTAssertEqual(preview.title, "What will be written")
        XCTAssertEqual(builds, 0)
        XCTAssertEqual(preview.text(), "{}")
        XCTAssertEqual(SettingsHelpRules.copyButton, "Copy")
    }
}
