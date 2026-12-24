import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F9: "Content is a Swift table, release → cards."
final class WhatsNewContentTests: XCTestCase {
    private func cards(_ version: ReleaseVersion) -> [WhatsNewCard] {
        WhatsNewContent.releases.first { $0.version == version }?.cards ?? []
    }

    /// The release checklist's line. It fails when the version is bumped, until the table has the
    /// release: with its cards, or with `cards: []` to say that it deliberately has none.
    func testTheRunningVersionHasItsCardsOrIsListedWithoutAny() throws {
        let text = try XCTUnwrap(AppVersion.running)
        let running = try XCTUnwrap(ReleaseVersion(text), text)
        XCTAssertTrue(
            WhatsNewContent.releases.contains { $0.version == running },
            "WhatsNewContent.releases has no entry for \(text)"
        )
    }

    func testTheCardsAreTheFiveOfTheSpecWithTheirControls() {
        XCTAssertEqual(cards(ReleaseVersion(4, 5)).map(\.title), [
            "Agents say what happened",
            "A limit that ran out says when it is back",
            "Answer from the keyboard",
            "Where the money and the tokens went",
        ])
        XCTAssertEqual(cards(ReleaseVersion(4, 5)).map(\.control), [.updateHooks, .limitAlerts, .answerKeys, nil])
        XCTAssertEqual(cards(ReleaseVersion(4, 4)).map(\.title), ["A heat guard for keep awake"])
        XCTAssertEqual(cards(ReleaseVersion(4, 4)).map(\.control), [.heatGuard])
    }

    /// The words, whole: a card promises what the feature does, and no more than its switch governs.
    func testTheSentences() {
        XCTAssertEqual(cards(ReleaseVersion(4, 5)).map(\.text), [
            "A Claude Code row says when its turn hit a limit, failed, was interrupted or waits for background agents, and a row shows its chat's name beside the project.",
            "Brioche tells you once, for a weekly limit too, and \"Warn when a limit is burning fast\" now covers weekly limits as well.",
            "⌃⌥⌘↩ allows and ⌃⌥⌘⌫ denies the one request that waits, from any app but the agent's own terminal.",
            "Overview's cost card has calendar months, and Insights has \"Where the tokens went\", both at API list prices.",
        ])
        XCTAssertEqual(cards(ReleaseVersion(4, 4)).map(\.text), [
            "Keep awake can end by itself when the Mac overheats with the lid closed.",
        ])
    }

    func testEveryReleaseIsListedOnceAndEveryCardIsATitleAndOneSentence() {
        let versions = WhatsNewContent.releases.map(\.version)
        XCTAssertEqual(Set(versions).count, versions.count)
        let all = WhatsNewContent.releases.flatMap(\.cards)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        for card in all {
            XCTAssertFalse(card.title.hasSuffix("."), card.title)
            XCTAssertTrue(card.text.hasSuffix("."), card.title)
            XCTAssertFalse(card.text.contains(". "), "one sentence: \(card.title)")
        }
    }
}
