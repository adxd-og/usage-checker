import XCTest
@testable import Omelette

/// Liquid-glass redesign spec § Principles 2: "No tinted chips under text. State is
/// coloured text or a dot." A provider tab's state line.
final class ProviderStateLabelTests: XCTestCase {
    func testALiveProviderHasNoStateLine() {
        XCTAssertNil(PopoverView.stateLabel(for: Fixture.snapshot(id: "claude")))
    }

    func testTheStateIsItsWordInItsColour() {
        XCTAssertEqual(PopoverView.stateLabel(for: Fixture.snapshot(id: "antigravity", state: .unavailable)),
                       OMColoredText(text: "Needs agy", token: .secondary))
        XCTAssertEqual(PopoverView.stateLabel(for: Fixture.snapshot(id: "antigravity", state: .notRunning)),
                       OMColoredText(text: "Not running", token: .secondary))
        XCTAssertEqual(PopoverView.stateLabel(for: Fixture.snapshot(id: "codex", state: .notSignedIn)),
                       OMColoredText(text: "Sign in needed", token: .warning))
        XCTAssertEqual(PopoverView.stateLabel(for: Fixture.snapshot(id: "grok", state: .error)),
                       OMColoredText(text: "Error", token: .critical))
    }

    /// Spec 2026-12-23 UX pass § U3, S27: the words name the state, as Settings and the CLI do; "Sign
    /// in" is the button inside, and VoiceOver hears where the label leads.
    func testTheStateIsNotTheButtonAndTheLabelSaysWhatItOpens() {
        XCTAssertEqual(RetainedCopy.chipText(for: .notSignedIn), "Sign in needed")
        XCTAssertEqual(ClaudeSignInCopy.signInButton, "Sign in")
        XCTAssertEqual(ProviderStateHelp.stateHint, "Shows how to fix it")
    }
}
