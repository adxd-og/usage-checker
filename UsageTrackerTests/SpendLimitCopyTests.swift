import XCTest
@testable import Omelette

/// Issue #1: a spend limit shown as a bare ring percent hides the two numbers the
/// account holder actually needs. `SpendLimitCopy.caption` is the one rule the
/// dashboard hero and the All-tab tile both draw from.
final class SpendLimitCopyTests: XCTestCase {
    private func extra(
        enabled: Bool = true,
        limit: Double = 1500,
        used: Double = 431.26
    ) -> ExtraUsage {
        ExtraUsage(
            isEnabled: enabled,
            monthlyLimit: limit,
            usedCredits: used,
            utilization: limit > 0 ? used / limit * 100 : 0
        )
    }

    // MARK: - Nothing to say

    func testAnAccountWithoutExtraUsageHasNoCaption() {
        XCTAssertNil(SpendLimitCopy.caption(nil, compact: false))
        XCTAssertNil(SpendLimitCopy.caption(nil, compact: true))
    }

    func testExtraUsageSwitchedOffHasNoCaption() {
        XCTAssertNil(SpendLimitCopy.caption(extra(enabled: false), compact: false))
    }

    func testAZeroLimitHasNothingToCompareAgainst() {
        XCTAssertNil(SpendLimitCopy.caption(extra(limit: 0, used: 0), compact: false))
        XCTAssertNil(SpendLimitCopy.caption(extra(limit: -10, used: 0), compact: false))
    }

    // MARK: - The two amounts

    func testTheCaptionSpellsTheUsedAmountWithCentsAndTheLimitWithout() {
        XCTAssertEqual(
            SpendLimitCopy.caption(extra(), compact: false),
            "$431.26 of $1,500"
        )
    }

    func testTheCompactCaptionDropsTheCentsForATenPointTile() {
        XCTAssertEqual(
            SpendLimitCopy.caption(extra(), compact: true),
            "$431 of $1,500"
        )
    }

    func testAFractionOfACentRoundsToTheNearestCent() {
        XCTAssertEqual(
            SpendLimitCopy.caption(extra(used: 431.256), compact: false),
            "$431.26 of $1,500"
        )
        XCTAssertEqual(
            SpendLimitCopy.caption(extra(used: 431.256), compact: true),
            "$431 of $1,500"
        )
    }

    func testALimitUnderAThousandCarriesNoGroupingSeparator() {
        XCTAssertEqual(
            SpendLimitCopy.caption(extra(limit: 200, used: 120), compact: true),
            "$120 of $200"
        )
        // Same pair the long way round: only the used amount gains its cents.
        XCTAssertEqual(
            SpendLimitCopy.caption(extra(limit: 200, used: 120), compact: false),
            "$120.00 of $200"
        )
    }

    /// Spec 2026-12-23 UX pass § U5, S33: the amounts are `MoneyCopy`'s, so the cents go from
    /// $10,000 as they do on every other surface.
    func testALargeSpendIsWrittenAsEveryOtherDollar() {
        let caption = SpendLimitCopy.caption(extra(limit: 20_000, used: 12_884.93), compact: false)
        XCTAssertEqual(caption, "$12,885 of $20,000")
    }

    // MARK: - Which bucket the views key on

    /// The hero the dashboard draws for a spend-limit account is the synthetic
    /// bucket `WindowRanking` builds, and it is identified by id — the label
    /// changes with the plan ("Spend limit" vs "Extra usage credits").
    func testTheSpendLimitHeroIsIdentifiedByItsIdNotItsLabel() {
        let service = Fixture.snapshot(
            id: "claude",
            plan: "Enterprise",
            buckets: [],
            extraUsage: extra()
        )
        let hero = WindowRanking.detailHero(for: service)
        XCTAssertEqual(hero?.id, WindowRanking.extraUsageBucketID(for: service))
        XCTAssertEqual(hero?.id, "claude_extra_usage")
        XCTAssertEqual(hero?.label, "Spend limit")
    }

    func testAServiceWithoutExtraUsageNeverProducesThatBucket() {
        let service = Fixture.snapshot(
            id: "claude",
            buckets: [Fixture.bucket(id: "five_hour", label: "Current session", percent: 30, kind: .session)]
        )
        let hero = WindowRanking.detailHero(for: service)
        XCTAssertEqual(hero?.id, "five_hour")
        XCTAssertNil(SpendLimitCopy.caption(service.extraUsage, compact: false))
    }
}
