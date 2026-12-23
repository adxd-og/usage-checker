import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P3, item 12: whether a provider's switch starts on is a
/// rule over a home folder and a file check, as Claude's is (`ClaudeInstalledRuleTests`). The
/// machine is passed in; no test looks at the real home.
final class ProviderInstalledRulesTests: XCTestCase {
    /// Not a real home: the rules only join paths onto it.
    private let home = "/test-home"

    func testCodexIsInstalledOnceItsCLIHasSignedIn() {
        XCTAssertTrue(CodexProvider.isCodexInstalled(home: home, fileExists: { $0 == "/test-home/.codex/auth.json" }))
        XCTAssertFalse(
            CodexProvider.isCodexInstalled(home: home, fileExists: { $0 == "/test-home/.codex" }),
            "a folder with no sign-in in it is not enough"
        )
    }

    func testGrokIsInstalledOnceItsCLIHasSignedIn() {
        XCTAssertTrue(GrokProvider.isGrokInstalled(home: home, fileExists: { $0 == "/test-home/.grok/auth.json" }))
        XCTAssertFalse(GrokProvider.isGrokInstalled(home: home, fileExists: { $0 == "/test-home/.grok" }))
    }

    func testAntigravityIsInstalledByItsAppOrEitherOfItsFolders() {
        let signs = [
            "/Applications/Antigravity.app",
            "/test-home/.gemini/antigravity-cli",
            "/test-home/.gemini/antigravity",
        ]
        for sign in signs {
            XCTAssertTrue(AntigravityProvider.isAntigravityInstalled(home: home, fileExists: { $0 == sign }), sign)
        }
        XCTAssertFalse(
            AntigravityProvider.isAntigravityInstalled(home: home, fileExists: { $0 == "/test-home/.gemini" }),
            "the Gemini CLI's folder alone is not Antigravity"
        )
    }

    func testNoSignOfAProviderLeavesItsSwitchOff() {
        XCTAssertFalse(CodexProvider.isCodexInstalled(home: home, fileExists: { _ in false }))
        XCTAssertFalse(GrokProvider.isGrokInstalled(home: home, fileExists: { _ in false }))
        XCTAssertFalse(AntigravityProvider.isAntigravityInstalled(home: home, fileExists: { _ in false }))
    }
}
