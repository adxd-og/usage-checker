import XCTest
@testable import Omelette

/// Spec 2026-11-03 § Status item, for the tour's last page: wherever a display shows the island the
/// tip says to click it; with none, the menu bar icon, which is always there then.
final class OnboardingCopyTests: XCTestCase {
    func testTheTourSaysToClickTheIslandWhereADisplayShowsIt() {
        XCTAssertEqual(
            OnboardingCopy.openTip(islandDisplayAttached: true),
            "the island at the top of the screen, or open Brioche again"
        )
        XCTAssertEqual(
            OnboardingCopy.openTip(islandDisplayAttached: StatusItemVisibilityRules.islandDisplayAttached([ScreenFixture.externalRight])),
            "the island at the top of the screen, or open Brioche again",
            "an external display alone shows the island"
        )
    }

    func testWithNoDisplayShowingTheIslandTheTourPointsAtTheMenuBarIcon() {
        XCTAssertEqual(OnboardingCopy.openTip(islandDisplayAttached: false), "the menu bar icon to open Brioche")
    }

    /// Spec 2026-11-10 Mistral provider § Surfaces: the first page names every provider.
    func testTheWelcomeNamesEveryProviderMistralIncluded() {
        XCTAssertEqual(
            OnboardingCopy.welcome,
            "Brioche watches your AI usage limits in real time, from the notch or the menu bar — Claude, Codex, Grok, Antigravity, Mistral — so you never get surprised by hitting a limit mid-task."
        )
    }

    /// Spec 2026-12-23 UX pass § U3, O8: seven hooks are async; the permission hook is not, and the
    /// tour said Claude Code never waits.
    @MainActor func testTheAgentsPageSaysThePermissionHookHoldsARequest() {
        XCTAssertEqual(PermissionBroker.holdWindow, 120, "\"two minutes\" below is this hold")
        let words = OnboardingCopy.agentsDescription
        XCTAssertTrue(words.contains("the permission hook holds a request for up to two minutes while the terminal is not in front"), words)
        XCTAssertFalse(words.contains("never waits on them"), words)
    }

    /// Spec 2026-12-23 UX pass § U5, S37.
    func testTheAgentsPageCallsWhatRunsAnAgent() {
        let words = OnboardingCopy.agentsDescription
        XCTAssertTrue(words.contains("which Claude Code agents are running, which one is **waiting for your approval**"), words)
    }

    /// The tour's switch and Settings' are one stored value, by one key.
    @MainActor func testTheToursPermissionSwitchIsTheSettingTheBrokerReads() {
        XCTAssertEqual(SettingsStore.agentsAnswerPermissionsKey, "agentsAnswerPermissions")
        XCTAssertTrue(SettingsStore.Defaults.agentsAnswerPermissions, "the default is unchanged")
        XCTAssertEqual(IntegrationsSettingsCopy.permissionsTitle, "Answer permission requests from Brioche")
    }

    /// The tour makes Settings' promise in Settings' words.
    func testTheAgentsPageSaysWhereAnEventGoes() {
        XCTAssertTrue(OnboardingCopy.agentsDescription.contains(IntegrationsSettingsCopy.claudeHooksCaption))
        XCTAssertFalse(OnboardingCopy.agentsDescription.contains("the session id"))
    }

    /// UX pass 2026-12-23, S38: the tour names the act as the island and the Agents card do.
    /// Settings › Integrations keeps Enable and Disable on all of its rows.
    func testTheHooksButtonSaysInstallHooksAsTheIslandAndTheAgentsCardDo() {
        for status: HookInstallStatus in [.notInstalled, .conflict("hooks is not an object")] {
            XCTAssertEqual(OnboardingCopy.hooksButton(status), "Install hooks")
            XCTAssertEqual(OnboardingCopy.hooksButton(status), AgentListCopy.installHooks)
        }
        XCTAssertEqual(OnboardingCopy.hooksButton(.outdated), "Update")
        XCTAssertEqual(OnboardingCopy.hooksButton(.installed), "Installed")
        XCTAssertTrue(AgentHooksPrompt.bannerBody.contains(AgentListCopy.hooksBannerNote), AgentHooksPrompt.bannerBody)
    }
}
