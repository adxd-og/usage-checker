import XCTest
import SwiftUI
@testable import Omelette

final class WindowRankingTests: XCTestCase {
    // MARK: usageStatusColor
    func testStatusColorIsGreenWhenComfortable() {
        XCTAssertEqual(usageStatusColor(0), .green)
        XCTAssertEqual(usageStatusColor(69.9), .green)
    }
    func testStatusColorIsOrangeFrom70() {
        XCTAssertEqual(usageStatusColor(70), .orange)
        XCTAssertEqual(usageStatusColor(89.9), .orange)
    }
    func testStatusColorIsRedFrom90() {
        XCTAssertEqual(usageStatusColor(90), .red)
        XCTAssertEqual(usageStatusColor(150), .red)
    }

    // MARK: hero
    private func claude(_ buckets: [UsageBucket], extra: ExtraUsage? = nil) -> ServiceSnapshot {
        Fixture.snapshot(id: "claude", buckets: buckets, extraUsage: extra)
    }
    private let session = Fixture.bucket(id: "five_hour", label: "Current session", percent: 37, kind: .session)
    private let weekly  = Fixture.bucket(id: "seven_day", label: "All models", percent: 52, kind: .weekly)
    private let opus    = Fixture.bucket(id: "seven_day_opus", label: "Opus only", percent: 90, kind: .modelSpecific)
    private let promo   = Fixture.bucket(id: "seven_day_promotional", label: "Promo pool", percent: 99, kind: .other)

    func testHeroIsWorstCoreWindowIgnoringModelScoped() {
        XCTAssertEqual(WindowRanking.heroBucket(for: claude([session, weekly, opus]))?.id, "seven_day")
    }
    func testHeroTieGoesToFirstInAPIOrder() {
        let a = Fixture.bucket(id: "five_hour", percent: 0, kind: .session)
        let b = Fixture.bucket(id: "seven_day", percent: 0, kind: .weekly)
        XCTAssertEqual(WindowRanking.heroBucket(for: claude([a, b]))?.id, "five_hour")
    }
    func testHeroIgnoresPromotionalUnlessAlone() {
        XCTAssertEqual(WindowRanking.heroBucket(for: claude([session, promo]))?.id, "five_hour")
        XCTAssertEqual(WindowRanking.heroBucket(for: claude([promo]))?.id, "seven_day_promotional")
    }
    func testHeroFallsBackToModelScopedWhenNothingElse() {
        XCTAssertEqual(WindowRanking.heroBucket(for: claude([opus]))?.id, "seven_day_opus")
    }
    func testExtraUsageCompetesWhenEnabled() {
        let extra = ExtraUsage(isEnabled: true, monthlyLimit: 50, usedCredits: 40, utilization: 80)
        let hero = WindowRanking.heroBucket(for: claude([session, weekly], extra: extra))
        XCTAssertEqual(hero?.id, "claude_extra_usage")
        XCTAssertEqual(hero?.label, "Extra usage credits")
        XCTAssertEqual(hero?.kind, .other)
    }
    func testExtraUsageIgnoredWhenDisabled() {
        let extra = ExtraUsage(isEnabled: false, monthlyLimit: 50, usedCredits: 40, utilization: 80)
        XCTAssertEqual(WindowRanking.heroBucket(for: claude([session, weekly], extra: extra))?.id, "seven_day")
    }
    func testHeroNilWithoutWindows() {
        XCTAssertNil(WindowRanking.heroBucket(for: claude([])))
    }
    func testACloudSessionCreditPoolNeverBecomesTheHero() {
        XCTAssertEqual(WindowRanking.heroBucket(for: claude([session, weekly, Fixture.cloudCredits]))?.id, "seven_day")
        // A scoped cap and the pool: the cap is the limit, the pool is money.
        XCTAssertEqual(WindowRanking.heroBucket(for: claude([opus, Fixture.cloudCredits]))?.id, "seven_day_opus")
        // All the account has: then it leads, like a lone promo pool.
        XCTAssertEqual(WindowRanking.heroBucket(for: claude([Fixture.cloudCredits]))?.id, "iguana_necktie")
    }
    func testACreditPoolNeverLeadsATileOrTakesItsSecondLine() {
        // No session window: the weekly leads the tile, and there is no other core
        // window for the bar under it — the pool is not one.
        let service = claude([weekly, opus, Fixture.cloudCredits])
        XCTAssertEqual(WindowRanking.tileHero(for: service)?.id, "seven_day")
        XCTAssertNil(WindowRanking.secondaryBucket(for: service))
    }

    // MARK: detail hero (provider tab)

    /// The provider tab answers "can I keep working right now", so the session
    /// window is the big ring even when a weekly is further along.
    func testDetailHeroPrefersTheSessionEvenWhenTheWeeklyIsHotter() {
        let service = claude([session, weekly, opus])
        XCTAssertEqual(WindowRanking.heroBucket(for: service)?.id, "seven_day", "ranked by constraint")
        XCTAssertEqual(WindowRanking.detailHero(for: service)?.id, "five_hour")
        // The weekly is still a window of the service, so the "Weekly limits"
        // ring row keeps listing "All models" instead of only the model-scoped one.
        XCTAssertTrue(service.buckets.contains { $0.id == "seven_day" })
    }

    func testDetailHeroFallsBackToTheWorstWindowWithoutASession() {
        XCTAssertEqual(WindowRanking.detailHero(for: claude([weekly, opus]))?.id, "seven_day")
        XCTAssertNil(WindowRanking.detailHero(for: claude([])))
    }

    func testDetailHeroIgnoresAPromotionalSession() {
        let promoSession = Fixture.bucket(
            id: "five_hour_promotional", label: "Promo session", percent: 99, kind: .session
        )
        XCTAssertEqual(WindowRanking.detailHero(for: claude([promoSession, session, weekly]))?.id, "five_hour")
    }

    // MARK: session rows

    func testSessionRowsKeepTheSessionWindowWhenTheWeeklyIsHero() {
        // Mid-week: weekly 52 % beats session 37 %, so the hero is "All models" —
        // the 5-hour window must still be listed.
        let service = claude([session, weekly, opus])
        let hero = WindowRanking.heroBucket(for: service)
        XCTAssertEqual(hero?.id, "seven_day")
        XCTAssertEqual(WindowRanking.sessionRows(for: service, hero: hero).map(\.id), ["five_hour"])
    }

    func testSessionRowsAreEmptyWhenTheSessionIsTheHero() {
        let hot = Fixture.bucket(id: "five_hour", label: "Current session", percent: 60, kind: .session)
        let service = claude([hot, weekly])
        let hero = WindowRanking.heroBucket(for: service)
        XCTAssertEqual(hero?.id, "five_hour")
        XCTAssertTrue(WindowRanking.sessionRows(for: service, hero: hero).isEmpty)
    }

    // MARK: secondary
    func testSecondaryPrefersAllModelsWeeklyWhenNotHero() {
        let hotSession = Fixture.bucket(id: "five_hour", label: "Current session", percent: 60, kind: .session)
        XCTAssertEqual(WindowRanking.secondaryBucket(for: claude([hotSession, weekly, opus]))?.id, "seven_day")
    }
    /// Only a service without a session window leads its tile with the weekly, and
    /// then the bar under the ring is the next-worst core window. A service that has
    /// a session leads with it and keeps the weekly for the bar — see
    /// `OMProviderTileTests`.
    func testSecondaryIsNextWorstCoreWhenWeeklyIsHero() {
        let quietWeekly = Fixture.bucket(id: "seven_day_other", label: "Other models", percent: 20, kind: .weekly)
        XCTAssertEqual(
            WindowRanking.secondaryBucket(for: claude([weekly, quietWeekly, opus]))?.id,
            "seven_day_other"
        )
    }
    func testSecondaryNilWithSingleWindow() {
        XCTAssertNil(WindowRanking.secondaryBucket(for: claude([session])))
    }

    // MARK: labels
    func testShortWindowLabel() {
        XCTAssertEqual(WindowRanking.shortWindowLabel("All models"), "All")
        XCTAssertEqual(WindowRanking.shortWindowLabel("Opus only"), "Opus")
        XCTAssertEqual(WindowRanking.shortWindowLabel("Fable only"), "Fable")
        XCTAssertEqual(WindowRanking.shortWindowLabel("Current session"), "Current session")
    }

    // MARK: remaining
    func testRemainingText() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(WindowRanking.remainingText(until: now.addingTimeInterval(2 * 3600 + 15 * 60), now: now), "2h 15m left")
        XCTAssertEqual(WindowRanking.remainingText(until: now.addingTimeInterval(-5), now: now), "resets now")
        XCTAssertNil(WindowRanking.remainingText(until: .distantFuture, now: now))
    }

    /// Spec 2026-12-23 UX pass § U5, S31: the tile counts down in `DurationCopy`'s words.
    func testATilesCountdownIsWrittenAsEveryOtherLengthOfTime() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(WindowRanking.remainingText(until: now.addingTimeInterval(30), now: now), "1m left")
        XCTAssertEqual(WindowRanking.remainingText(until: now.addingTimeInterval(2 * 3_600), now: now), "2h left")
        XCTAssertEqual(WindowRanking.remainingText(until: now.addingTimeInterval(86_400), now: now), "1d left")
    }

    // MARK: cost tile
    func testCostTotalAndBreakdown() {
        let services = [
            Fixture.snapshot(id: "claude", displayName: "Claude", weekCost: 15.6),
            Fixture.snapshot(id: "codex", displayName: "Codex", weekCost: 8.2),
            Fixture.snapshot(id: "grok", displayName: "Grok", weekCost: nil),
        ]
        XCTAssertEqual(OMCostTile.total(services), 23.8, accuracy: 0.001)
        // The tile formats in the viewer's locale (as the popover already does),
        // so the wording assertion pins en_US — this machine's own en_LT renders
        // the same amount as "US$15,60".
        XCTAssertEqual(
            OMCostTile.breakdown(services, locale: Locale(identifier: "en_US")),
            "Claude $15.60 · Codex $8.20"
        )
        XCTAssertEqual(OMCostTile.total([Fixture.snapshot(id: "grok", weekCost: nil)]), 0)
    }

    // MARK: hero phrase
    func testStatusPhraseWording() {
        XCTAssertEqual(OMHero.statusPhrase(10), "Plenty of headroom")
        XCTAssertEqual(OMHero.statusPhrase(50), "On track")
        XCTAssertEqual(OMHero.statusPhrase(70), "Running hot")
        XCTAssertEqual(OMHero.statusPhrase(90), "Almost at the limit")
    }

    // MARK: OMRing sizes
    func testWidgetRingSizeMatchesTheSmallWidget() {
        // 158 pt widget − 2×16 pt default content margins − 2×8 pt pad ≈ the ring
        // the widget drew before it used OMRing; keep the number pinned.
        XCTAssertEqual(OMRing.Size.widget.diameter, 110)
        XCTAssertEqual(OMRing.Size.widget.lineWidth, 10)
        XCTAssertEqual(OMRing.Size.widget.labelFont, OMFont.heroNumeral)
        // The existing sizes must not shift while the case is added.
        XCTAssertEqual(OMRing.Size.hero.diameter, 84)
        XCTAssertEqual(OMRing.Size.mini.labelFont, nil)
    }
}
