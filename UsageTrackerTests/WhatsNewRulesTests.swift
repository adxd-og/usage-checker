import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F9: what a launch does about What's new, from the stored mark, the
/// running version, the tour, the island and the table of cards.
final class WhatsNewRulesTests: XCTestCase {
    private func release(_ version: String, cards: Int, control: WhatsNewControl? = nil) -> WhatsNewRelease {
        WhatsNewRelease(version: ReleaseVersion(version)!, cards: (0..<cards).map {
            WhatsNewCard(title: "\(version) card \($0 + 1)", text: "A sentence.", control: control)
        })
    }

    private func action(
        stored: String?, current: String? = "4.5.0", seen: Bool = true, _ cards: [WhatsNewRelease]
    ) -> WhatsNewRules.Action {
        WhatsNewRules.action(stored: stored, current: current, hasSeenOnboarding: seen, cards: cards)
    }

    /// "4.5: 2" for each release, in the order shown.
    private func lines(_ releases: [WhatsNewRelease]) -> [String] {
        releases.map { "\($0.version.text): \($0.cards.count)" }
    }

    private func shown(_ action: WhatsNewRules.Action) -> [String] {
        guard case .show(let releases) = action else { return [] }
        return lines(releases)
    }

    /// The facts' table, row by row.
    func testALaunchDoesWhatTheTableSays() {
        let cards = [release("4.5", cards: 2)]
        let none = [release("4.5", cards: 0)]
        XCTAssertEqual(action(stored: nil, seen: true, cards), .show(cards), "came from 4.4 or earlier")
        XCTAssertEqual(action(stored: nil, seen: false, cards), .markOnly, "a fresh install")
        XCTAssertEqual(action(stored: "4.4.0", seen: true, cards), .show(cards))
        for seen in [true, false] {
            XCTAssertEqual(action(stored: "4.5.0", seen: seen, cards), .nothing, "the same version")
            XCTAssertEqual(action(stored: "4.5", seen: seen, cards), .nothing, "the same version")
            XCTAssertEqual(action(stored: "4.6.0", seen: seen, cards), .nothing, "a downgrade")
            XCTAssertEqual(action(stored: "4.4.0", seen: seen, none), .markOnly, "a release without cards")
            XCTAssertEqual(action(stored: "4.4.0", seen: seen, []), .markOnly, "a release without cards")
        }
    }

    /// The tour is not over and the update has cards: they are kept for the next launch, not lost.
    func testAnUpdateFoundWithTheTourOpenIsLeftForTheNextLaunch() {
        XCTAssertEqual(action(stored: "4.4.0", seen: false, [release("4.5", cards: 2)]), .nothing)
    }

    func testAVersionNobodyCanReadShowsNothingAndABrokenMarkIsNoMark() {
        let cards = [release("4.5", cards: 1)]
        XCTAssertEqual(action(stored: "4.4.0", current: nil, cards), .nothing)
        XCTAssertEqual(action(stored: "4.4.0", current: "4.5-beta", cards), .nothing)
        XCTAssertEqual(action(stored: "", cards), .show(cards))
        XCTAssertEqual(action(stored: "four", cards), .show(cards))
    }

    /// Every release after the mark up to the running one, whatever the table's order. One the table
    /// has ahead of the running version is not announced.
    func testSeveralMissedReleasesComeNewestFirst() {
        let table = ["4.3", "4.5", "4.2", "4.6", "4.4"].map { release($0, cards: 1) }
        XCTAssertEqual(shown(action(stored: "4.2.0", table)), ["4.5: 1", "4.4: 1", "4.3: 1"])
        XCTAssertEqual(shown(action(stored: "4.4.1", table)), ["4.5: 1"])
    }

    func testVersionsAreComparedAsNumbers() {
        let table = [release("4.10", cards: 1), release("4.9", cards: 1)]
        XCTAssertEqual(shown(action(stored: "4.9.0", current: "4.10.0", table)), ["4.10: 1"])
        XCTAssertEqual(action(stored: "4.10.0", current: "4.9.0", table), .nothing)
    }

    func testFiveCardsAtMostAndAReleaseWithNoneLeftIsNotNamed() {
        XCTAssertEqual(WhatsNewRules.mostCards, 5)
        let table = [release("4.3", cards: 2), release("4.4", cards: 3), release("4.5", cards: 4)]
        let result = action(stored: nil, table)
        XCTAssertEqual(shown(result), ["4.5: 4", "4.4: 1"])
        guard case .show(let releases) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(releases[1].cards.map(\.title), ["4.4 card 1"], "the first of them")
    }

    /// Ruling 3: where Settings does not offer keep awake the heat guard's card is left out, and its
    /// place among the five goes to the next card.
    func testTheHeatGuardsCardIsLeftOutBeforeTheFiveAreCounted() {
        let table = [
            release("4.5", cards: 4), release("4.4", cards: 1, control: .heatGuard), release("4.3", cards: 1),
        ]
        let laptop = WhatsNewRules.offered(table, keepAwakeIsOffered: true)
        XCTAssertEqual(laptop, table)
        XCTAssertEqual(shown(action(stored: nil, laptop)), ["4.5: 4", "4.4: 1"])
        let desktop = WhatsNewRules.offered(table, keepAwakeIsOffered: false)
        XCTAssertEqual(shown(action(stored: nil, desktop)), ["4.5: 4", "4.3: 1"])
        XCTAssertEqual(action(stored: "4.3.0", current: "4.4.0", desktop), .markOnly, "its only card was that one")
    }

    /// Ruling 2: the island's own first launch after an update has this one.
    func testALaunchThatOpenedTheIslandKeepsTheCardsForTheNextOne() {
        func launch(stored: String?, seen: Bool = true, island: Bool, _ cards: [WhatsNewRelease]) -> WhatsNewRules.Action {
            WhatsNewRules.launch(
                stored: stored, current: "4.5.0", hasSeenOnboarding: seen, islandOpened: island, cards: cards
            )
        }
        let cards = [release("4.5", cards: 1)]
        XCTAssertEqual(launch(stored: nil, island: true, cards), .nothing)
        XCTAssertEqual(launch(stored: nil, island: false, cards), .show(cards))
        XCTAssertEqual(launch(stored: "4.4.0", island: true, []), .markOnly, "no cards to keep")
        XCTAssertEqual(launch(stored: nil, seen: false, island: false, cards), .markOnly)
    }

    /// The row in Settings opens the window on an older copy too, and must not bring the newer
    /// release's cards back for the next update.
    func testTheMarkIsTheRunningVersionAndIsNeverLowered() {
        XCTAssertEqual(WhatsNewRules.mark(stored: nil, current: "4.5.0"), "4.5.0")
        XCTAssertEqual(WhatsNewRules.mark(stored: "4.4.0", current: "4.5.0"), "4.5.0")
        XCTAssertEqual(WhatsNewRules.mark(stored: "four", current: "4.5.0"), "4.5.0")
        XCTAssertNil(WhatsNewRules.mark(stored: "4.5", current: "4.5.0"), "already there")
        XCTAssertNil(WhatsNewRules.mark(stored: "4.10.0", current: "4.9.0"), "a downgrade")
        XCTAssertNil(WhatsNewRules.mark(stored: nil, current: nil))
        XCTAssertNil(WhatsNewRules.mark(stored: nil, current: "4.6-beta"))
    }

    /// A Debug copy shares the installed copy's preferences: with one mark between them, looking at
    /// the window in the one would use up the cards of the other.
    func testADebugBuildKeepsAMarkOfItsOwn() {
        XCTAssertEqual(WhatsNewRules.markKey(isDebugBuild: false), "whatsNewSeenVersion")
        XCTAssertEqual(WhatsNewRules.markKey(isDebugBuild: true), "whatsNewSeenVersionDebug")
    }

    /// The window says "Find this again in Settings › General": the row has the launch's cards, or more.
    func testTheRowHasEveryCardALaunchShowed() {
        let table = [release("4.5", cards: 4), release("4.4", cards: 1)]
        XCTAssertEqual(action(stored: nil, table), .show(WhatsNewRules.newest(in: table)), "from 4.4 to 4.5")
        XCTAssertEqual(lines(WhatsNewRules.newest(in: table)), ["4.5: 4", "4.4: 1"])
        let next = [release("4.6", cards: 2)] + table
        XCTAssertEqual(shown(action(stored: "4.5.0", current: "4.6.0", next)), ["4.6: 2"])
        XCTAssertEqual(lines(WhatsNewRules.newest(in: next)), ["4.6: 2", "4.5: 3"])
    }

    /// It is not asked which release is running: a fix release without cards has the others'.
    func testTheRowShowsTheNewestFiveCardsOfTheTable() {
        let table = [release("4.4", cards: 1), release("4.5.1", cards: 0), release("4.5", cards: 2)]
        XCTAssertEqual(lines(WhatsNewRules.newest(in: table)), ["4.5: 2", "4.4: 1"])
        XCTAssertEqual(lines(WhatsNewRules.newest(in: [release("5.0", cards: 7)])), ["5.0: 5"])
        XCTAssertEqual(lines(WhatsNewRules.newest(in: [release("4.5.1", cards: 0)])), [])
        let guarded = [
            release("4.5", cards: 4), release("4.4", cards: 1, control: .heatGuard), release("4.3", cards: 1),
        ]
        XCTAssertEqual(
            lines(WhatsNewRules.newest(in: WhatsNewRules.offered(guarded, keepAwakeIsOffered: false))),
            ["4.5: 4", "4.3: 1"], "left out before the five are counted"
        )
    }
}
