import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F9: the window's own words, the names of the cards' controls, and
/// what VoiceOver reads.
final class WhatsNewCopyTests: XCTestCase {
    private let card = WhatsNewCard(title: "A title", text: "A sentence.")

    func testTheHeadingNamesTheNewestReleaseAndAnOlderOneIsNamedAboveItsCards() {
        let newest = ReleaseVersion(4, 5)
        XCTAssertEqual(WhatsNewCopy.heading(newest), "What's new in Brioche 4.5")
        XCTAssertNil(WhatsNewCopy.sectionHeader(newest, newest: newest), "the heading has said it")
        XCTAssertEqual(WhatsNewCopy.sectionHeader(ReleaseVersion(4, 4), newest: newest), "From Brioche 4.4")
    }

    func testTheWindowsWords() {
        XCTAssertEqual(WhatsNewCopy.windowTitle, "What's new")
        XCTAssertEqual(WhatsNewCopy.doneButton, "Done")
        XCTAssertEqual(WhatsNewCopy.updateHooksButton, "Update hooks")
        XCTAssertEqual(WhatsNewCopy.whereToFindIt, "Find this again in Settings › General.")
    }

    /// The title is a heading of its own, so it is not said again here.
    func testUnderItsTitleACardIsReadInOneGo() {
        XCTAssertEqual(WhatsNewCopy.spoken(card, note: nil, error: nil), "A sentence.")
        XCTAssertEqual(WhatsNewCopy.spoken(card, note: "A note.", error: "It failed."), "A sentence. A note. It failed.")
    }

    /// The card has the symbols, and so has the line about a key macOS refused.
    func testTheKeysAreSpelledOutForVoiceOver() throws {
        let keys = try XCTUnwrap(WhatsNewContent.releases.flatMap(\.cards).first { $0.control == .answerKeys })
        XCTAssertEqual(
            WhatsNewCopy.spoken(keys, note: nil, error: nil),
            "Control-Option-Command-Return allows and Control-Option-Command-Delete denies the one request that waits, from any app but the agent's own terminal."
        )
        let refused = HotkeyCopy.answersNote(
            isOn: true, requestsAreHeld: true,
            refusals: [.allow: Hotkey.takenStatus, .deny: Hotkey.takenStatus]
        )
        let spoken = WhatsNewCopy.spoken(keys, note: refused?.text, error: nil)
        XCTAssertTrue(spoken.contains("has reserved Control-Option-Command-Return and Control-Option-Command-Delete"), spoken)
        XCTAssertFalse(spoken.contains("⌘"), spoken)
    }

    /// A card implies no more than its switch does: the control has the name of its row in Settings,
    /// from the same rule, and says where that row is.
    func testAControlHasTheNameAndThePlaceItHasInSettings() {
        XCTAssertEqual(WhatsNewControl.allCases.map(WhatsNewCopy.controlLabel), [
            IntegrationsSettingsCopy.hooksTitle,
            NotificationsSettingsCopy.resetTitle,
            HotkeyCopy.answersTitle,
            GeneralSettingsCopy.keepAwakeThermalTitle,
        ])
        XCTAssertEqual(WhatsNewControl.allCases.map(WhatsNewCopy.controlPlace), [
            "Also in Settings › Integrations › Claude Code.",
            "Also in Settings › Notifications.",
            "Also in Settings › Integrations.",
            "Also in Settings › General.",
        ])
    }
}
