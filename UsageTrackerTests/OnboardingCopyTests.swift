import UserNotifications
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

    /// Spec 2026-12-23 UX pass § U3, O8: the tour said Claude Code never waits, and it waits for the
    /// permission hook. Since features 4.5 § F5 also for the interrupt's, where that one is installed.
    @MainActor func testTheAgentsPageSaysThePermissionHookHoldsARequest() {
        XCTAssertEqual(PermissionBroker.holdWindow, 120, "\"two minutes\" below is this hold")
        let words = OnboardingCopy.agentsDescription
        XCTAssertTrue(words.contains("the permission hook holds a request for up to two minutes while the terminal is not in front"), words)
        XCTAssertTrue(words.contains("Claude Code waits for that one and, where there is one, for the hook that reports an interrupt, which answers at once. It waits for no other."), words)
        XCTAssertFalse(words.contains("only one of the hooks"), words)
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

    // MARK: - A state is a dot and words (spec 2026-12-23 UX pass § U6, S39)

    func testTheKeychainCardsStateIsADotAndWords() {
        XCTAssertEqual(OnboardingCopy.keychainStatus(isReadable: nil), SettingsStatus(text: "Checking…", dot: .muted))
        XCTAssertEqual(OnboardingCopy.keychainStatus(isReadable: true), SettingsStatus(text: "Access granted", dot: .ok))
        XCTAssertEqual(OnboardingCopy.keychainStatus(isReadable: false), SettingsStatus(text: "Not granted yet", dot: .warning))
    }

    func testTheNotificationCardsStateIsWhatMacOSAnswered() {
        XCTAssertEqual(
            OnboardingCopy.notificationStatus(.authorized), SettingsStatus(text: "Notifications: enabled", dot: .ok)
        )
        XCTAssertEqual(
            OnboardingCopy.notificationStatus(.provisional), SettingsStatus(text: "Notifications: provisional", dot: .ok)
        )
        XCTAssertEqual(
            OnboardingCopy.notificationStatus(.denied), SettingsStatus(text: "Notifications: blocked", dot: .critical)
        )
        XCTAssertEqual(
            OnboardingCopy.notificationStatus(.notDetermined),
            SettingsStatus(text: "Notifications: not requested yet", dot: .muted)
        )
    }

    /// Settings' own dot; a conflict says the reason the installer found.
    func testTheHooksStateHasSettingsDotAndAConflictSaysItsReason() {
        XCTAssertEqual(OnboardingCopy.hooksStatus(.installed), SettingsStatus(text: "Hooks installed", dot: .ok))
        XCTAssertEqual(
            OnboardingCopy.hooksStatus(.outdated),
            SettingsStatus(text: "Hooks installed — older than this build", dot: .warning)
        )
        XCTAssertEqual(OnboardingCopy.hooksStatus(.notInstalled), SettingsStatus(text: "Not enabled", dot: .muted))
        XCTAssertEqual(
            OnboardingCopy.hooksStatus(.conflict("hooks is not an object")),
            SettingsStatus(text: "hooks is not an object", dot: .critical)
        )
    }
}
