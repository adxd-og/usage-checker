import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, S38: the act has one name wherever a button offers it, and the
/// agents list's words are a rule's.
final class AgentListCopyTests: XCTestCase {
    func testTheActIsInstallHooks() {
        XCTAssertEqual(AgentListCopy.installHooks, "Install hooks")
    }

    /// The link under the list opens Settings, the prompt's button writes the file: each says so.
    func testEachButtonsHelpSaysWhatItDoes() {
        XCTAssertEqual(
            AgentListCopy.installHooksLinkHelp,
            "Opens Settings, where Brioche's hooks make states exact instead of guessed from log files"
        )
        XCTAssertEqual(AgentListCopy.installHooksPromptHelp, "Writes Brioche's hooks into ~/.claude/settings.json")
    }

    func testTheBannersSentenceStartsWithItsButtonsName() {
        XCTAssertEqual(AgentListCopy.hooksBannerNote, "Install hooks adds them to ~/.claude/settings.json")
        XCTAssertTrue(AgentListCopy.hooksBannerNote.hasPrefix(AgentListCopy.installHooks))
    }

    func testTheEmptyListSaysTheSameInTheIslandAndOnTheDashboard() {
        XCTAssertEqual(AgentListCopy.empty, "No agent sessions")
        XCTAssertEqual(AgentsCopy.liveEmpty, AgentListCopy.empty)
        XCTAssertEqual(AgentListCopy.notNow, "Not now")
    }
}
