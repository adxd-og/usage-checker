import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O30 / S9: one rule writes a path into Settings, from the tab's
/// own name, so a tab that is renamed or merged takes its paths with it. The hooks' words still
/// said "Settings → Agents", a tab 3.0 removed.
final class SettingsPathTests: XCTestCase {
    func testAPathIsTheWindowTheTabsOwnNameAndWhatIsOnIt() {
        XCTAssertEqual(SettingsPath.path(.integrations), "Settings › Integrations")
        XCTAssertEqual(SettingsPath.path(.menuBar), "Settings › Menu bar")
        XCTAssertEqual(SettingsPath.path(.advanced, "Keychain access"), "Settings › Advanced › Keychain access")
    }

    @MainActor func testEverySentenceAboutTheHooksNamesTheTabTheyAreOn() {
        XCTAssertEqual(SettingsTab.route(legacyID: SettingsRoute.agentsTab), .integrations, "where the same button goes")
        for words in [
            OMHooksPromptRow.caption, OMHooksPromptRow.dismissHelp,
            AgentHooksPrompt.bannerBody, OnboardingCopy.agentsDescription,
        ] {
            XCTAssertTrue(words.contains(SettingsPath.path(.integrations)), words)
            XCTAssertFalse(words.contains("→"), words)
            XCTAssertFalse(words.contains("› Agents"), words)
        }
    }

    func testTheOtherPathsReadTheSameWay() {
        XCTAssertTrue(OnboardingView.keychainDescription.contains("Settings › Advanced › **"))
        XCTAssertFalse(OnboardingView.keychainDescription.contains("→"))
        XCTAssertTrue(ClaudeSignInCopy.deniedHelp.contains(SettingsPath.path(.advanced)))
        XCTAssertTrue(PetSettingsCopy.onboardingCaption.hasSuffix("\(SettingsPath.path(.pet))."))
    }

    func testTheBannerKeepsItsTitleAndSaysWhatItsButtonDoes() {
        XCTAssertEqual(AgentHooksPrompt.bannerTitle, "See what your agents are doing")
        XCTAssertEqual(
            AgentHooksPrompt.bannerBody,
            "Brioche can show which Claude Code session is working or waiting for you. Install hooks adds them to ~/.claude/settings.json; reversible in Settings › Integrations."
        )
    }
}
