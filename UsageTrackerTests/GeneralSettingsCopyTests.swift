import XCTest
@testable import Omelette

/// Liquid-glass spec § Design → Settings, "General: Launch at login, popover shortcut,
/// refresh interval, updates, version, GitHub", in `Settings-General.dc.html`'s words,
/// less the popover shortcut (removed on the owner's decision, 2026-09-26).
/// § Decisions: bracketed placeholders are the live values.
final class GeneralSettingsCopyTests: XCTestCase {
    func testTheVersionRowKeepsTheBuildABugReportNeeds() {
        XCTAssertEqual(GeneralSettingsCopy.versionTitle(version: "2.7.1", build: "38"), "Brioche 2.7.1 (38)")
    }

    func testWithoutABuildTheVersionRowIsTheLabel() {
        XCTAssertEqual(GeneralSettingsCopy.versionTitle(version: "2.7.1", build: nil), "Brioche 2.7.1")
        XCTAssertEqual(GeneralSettingsCopy.versionTitle(version: " 2.7.1 ", build: "  "), "Brioche 2.7.1")
    }

    func testWithoutAVersionTheRowIsTheAppsName() {
        XCTAssertEqual(GeneralSettingsCopy.versionTitle(version: nil, build: "38"), "Brioche")
    }

    func testTheGitHubRowNamesTheRepository() {
        XCTAssertEqual(GeneralSettingsCopy.githubTitle, "GitHub")
        XCTAssertEqual(GeneralSettingsCopy.githubLinkText, "adxd-og/usage-checker")
    }

    /// Features 4.5 § F9: "a "What's new" row in Settings reopens it".
    func testTheWhatsNewRowSaysWhatItOpens() {
        XCTAssertEqual(GeneralSettingsCopy.whatsNewTitle, "What's new")
        XCTAssertEqual(GeneralSettingsCopy.whatsNewCaption, "What the latest releases brought, with their switches.")
        XCTAssertEqual(GeneralSettingsCopy.whatsNewButton, "Show")
    }

    func testTheRowsReadAsTheMockup() {
        XCTAssertEqual(GeneralSettingsCopy.startupHeader, "Startup")
        XCTAssertEqual(GeneralSettingsCopy.launchAtLoginTitle, "Launch at login")
        XCTAssertEqual(GeneralSettingsCopy.refreshHeader, "Refresh")
        XCTAssertEqual(GeneralSettingsCopy.refreshTitle, "Update every")
        XCTAssertEqual(GeneralSettingsCopy.refreshFooter, "Faster is closer to real time but can hit rate limits.")
        XCTAssertEqual(GeneralSettingsCopy.updatesHeader, "Updates")
        XCTAssertEqual(GeneralSettingsCopy.autoCheckTitle, "Check for updates automatically")
        XCTAssertEqual(GeneralSettingsCopy.checkNowButton, "Check now")
    }

    /// Keep-awake spec 2026-10-26 § UI: "Settings › General, section "Keep awake": the floor
    /// switch"; § Behaviour: "End below 25% on battery".
    func testTheKeepAwakeSectionReadsAsTheSpec() {
        XCTAssertEqual(GeneralSettingsCopy.keepAwakeHeader, "Keep awake")
        XCTAssertEqual(GeneralSettingsCopy.keepAwakeFloorTitle, "End below 25% on battery")
        XCTAssertEqual(GeneralSettingsCopy.keepAwakeFooter, "Keep awake with the lid closed ends on time even when Brioche is not running, and never resumes after a restart.")
    }

    /// Spec 2026-11-03 § P4: the switch that turns the virtual notch off; Show in menu bar has its
    /// own tab since spec 2026-12-23 UX pass § U3, O9. Features 4.5, "Status items under the pill":
    /// macOS keeps menu bar icons clear of a real notch and not of the pill, and the caption says so.
    func testTheVirtualNotchSwitchSaysWhatItDoesAndWhatOffBringsBack() {
        XCTAssertEqual(GeneralSettingsCopy.islandHeader, "Island")
        XCTAssertEqual(GeneralSettingsCopy.virtualNotchTitle, "Island on displays without a notch")
        XCTAssertEqual(
            GeneralSettingsCopy.virtualNotchCaption,
            "A black pill in the middle of the menu bar opens Brioche. With many menu bar icons, the ones that reach it are under the pill and cannot be clicked. Off: the menu bar icon opens it there, as before 4.1; with a notched display attached, turn on Show in menu bar in Settings › Menu bar."
        )
    }

    /// Spec 2026-12-23 UX pass § U3, O9: the switch turns every surface around, not the menu bar's
    /// alone, so it left the Menu bar tab. Its words did not change.
    func testCountDownRemainingIsAGeneralSetting() {
        XCTAssertEqual(GeneralSettingsCopy.percentagesHeader, "Percentages")
        XCTAssertEqual(GeneralSettingsCopy.countDownTitle, "Count down remaining instead of used")
        XCTAssertEqual(
            GeneralSettingsCopy.countDownCaption,
            "Everywhere: menu bar, island, dashboard, widgets, CLI. Colours and alerts still follow what you used."
        )
    }
}
