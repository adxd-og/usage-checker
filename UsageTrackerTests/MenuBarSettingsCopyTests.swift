import XCTest
@testable import Omelette

/// Liquid-glass spec § Design → Settings, "Menu bar: percentage mode, count down
/// remaining, providers shown in the menu bar, agents in the menu bar"
/// (`Settings-Menubar.dc.html`). The provider rules are 2.x General › Menu bar's.
final class MenuBarSettingsCopyTests: XCTestCase {
    private let claude = Fixture.snapshot(
        id: "claude", displayName: "Claude",
        buckets: [Fixture.bucket(id: "five_hour", label: "Current session", percent: 42, kind: .session)]
    )
    private let codex = Fixture.snapshot(
        id: "codex", displayName: "Codex",
        buckets: [Fixture.bucket(id: "primary", label: "5h", percent: 10, kind: .session)]
    )
    private let grokSpend = Fixture.snapshot(id: "grok", displayName: "Grok", buckets: [], weekCost: 3.2)
    private let silentAntigravity = Fixture.snapshot(
        id: "antigravity", displayName: "Antigravity", buckets: [], state: .notRunning
    )

    func testOnlyProvidersWithSomethingToShowCanTakeAPlace() {
        XCTAssertEqual(
            MenuBarSettingsCopy.candidates([claude, silentAntigravity, grokSpend]).map(\.id),
            ["claude", "grok"]
        )
    }

    func testTheLastVisibleProviderCannotBeHidden() {
        XCTAssertFalse(MenuBarSettingsCopy.canHide("claude", candidates: [claude, codex], hidden: ["codex"]))
    }

    func testAHiddenProviderCanAlwaysComeBack() {
        XCTAssertTrue(MenuBarSettingsCopy.canHide("codex", candidates: [claude, codex], hidden: ["codex"]))
    }

    func testWithTwoVisibleEitherCanBeHidden() {
        XCTAssertTrue(MenuBarSettingsCopy.canHide("claude", candidates: [claude, codex], hidden: []))
        XCTAssertTrue(MenuBarSettingsCopy.canHide("codex", candidates: [claude, codex], hidden: []))
    }

    func testAHiddenProviderThatNoLongerReportsDoesNotCountAsVisible() {
        XCTAssertFalse(MenuBarSettingsCopy.canHide("claude", candidates: [claude], hidden: ["gemini"]))
    }

    func testTheSwitchIsNamedForVoiceOverAsIn2x() {
        XCTAssertEqual(MenuBarSettingsCopy.switchLabel("Codex"), "Show Codex")
    }

    func testTheLogoIsTheProvidersAtTwentyPoints() {
        XCTAssertEqual(
            MenuBarSettingsCopy.logo(for: codex),
            SettingsLogo(serviceID: "codex", sfFallback: "sparkles", boxSize: 20, glyphSize: 15)
        )
    }

    func testTheRowsReadAsTheMockup() {
        XCTAssertEqual(MenuBarSettingsCopy.numbersHeader, "Numbers")
        XCTAssertEqual(MenuBarSettingsCopy.percentageTitle, "Show the percentage")
        XCTAssertEqual(MenuBarSettingsCopy.providersHeader, "Providers in the menu bar")
        XCTAssertEqual(
            MenuBarSettingsCopy.providersFooter,
            "Hidden providers stay in the island, widgets and notifications. The last one can't be hidden."
        )
        XCTAssertEqual(MenuBarSettingsCopy.providersEmpty, "Providers appear here once they report usage.")
        XCTAssertEqual(MenuBarSettingsCopy.agentsHeader, "Agents")
        XCTAssertEqual(MenuBarSettingsCopy.agentsTitle, "Show agents in the menu bar")
    }

    /// Spec 2026-11-19 agent resources, Decision 2: the switch sits with the agents' options and
    /// names both scales; its words are the plan's (R11).
    func testTheCPUScaleRowNamesBothScales() {
        XCTAssertEqual(MenuBarSettingsCopy.cpuScaleTitle, "CPU figures")
        XCTAssertEqual(
            MenuBarSettingsCopy.cpuScaleCaption,
            "In the island and the Agents tab. Per core: one busy core is 100%, as in Activity Monitor. Whole Mac: all cores together are 100%."
        )
        XCTAssertEqual(AgentCPUScale.allCases.map(\.displayName), ["Per core", "Whole Mac"])
    }

    /// Spec 2026-12-23 UX pass § U3, O9: the switch the rest of the tab hangs on is its first row.
    func testShowInMenuBarHeadsTheTab() {
        XCTAssertEqual(MenuBarSettingsCopy.iconHeader, "Menu bar icon")
        XCTAssertEqual(MenuBarSettingsCopy.showInMenuBarTitle, "Show in menu bar")
    }

    func testWhileTheIconIsHiddenOneLineSaysWhyTheRestIsDimmed() {
        XCTAssertEqual(MenuBarSettingsCopy.offNote(itemShown: false), "Turn it on to use the dimmed settings below.")
        XCTAssertNil(MenuBarSettingsCopy.offNote(itemShown: true))
        // With no display showing the island the icon is there whatever is stored, so nothing dims.
        let forced = StatusItemVisibilityRules.isShown(setting: false, islandDisplayAttached: false)
        XCTAssertNil(MenuBarSettingsCopy.offNote(itemShown: forced))
    }
}
