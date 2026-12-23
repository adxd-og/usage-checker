import XCTest
@testable import Omelette

final class BurnVerdictTests: XCTestCase {
    /// Spec 2026-12-23 UX pass § U5, S31: the estimate is a `DurationCopy` length.
    func testTheEstimateIsWrittenAsEveryOtherLengthOfTime() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let week = Fixture.bucket(id: "seven_day", percent: 40, resetsAt: now.addingTimeInterval(6 * 86_400), kind: .weekly)
        func text(_ seconds: TimeInterval) -> String? {
            BurnVerdict.make(burn: Fixture.prediction(secondsToLimit: seconds, bucketId: "seven_day"),
                             sessionBuckets: [week], now: now)?.text
        }
        XCTAssertEqual(text(2 * 3_600 + 15 * 60), "At this pace, limit in ~2h 15m")
        XCTAssertEqual(text(2 * 3_600), "At this pace, limit in ~2h")
        XCTAssertEqual(text(3 * 86_400 + 3_600), "At this pace, limit in ~3d 1h")
    }

    func testNilWithoutPrediction() {
        let session = Fixture.bucket(id: "five_hour", percent: 40, resetsAt: Date().addingTimeInterval(3600), kind: .session)
        XCTAssertNil(BurnVerdict.make(burn: nil, sessionBuckets: [session]))
    }

    func testWillHitWhenLimitComesBeforeReset() {
        let now = Date()
        let session = Fixture.bucket(id: "five_hour", percent: 40, resetsAt: now.addingTimeInterval(2 * 3600), kind: .session)
        let burn = Fixture.prediction(secondsToLimit: 30 * 60, bucketId: "five_hour")
        let verdict = BurnVerdict.make(burn: burn, sessionBuckets: [session], now: now)
        XCTAssertEqual(verdict, BurnVerdict(willHit: true, text: "At this pace, limit in ~30m"))
    }

    func testSafeWhenResetComesFirst() {
        let now = Date()
        let session = Fixture.bucket(id: "five_hour", percent: 40, resetsAt: now.addingTimeInterval(30 * 60), kind: .session)
        let burn = Fixture.prediction(secondsToLimit: 2 * 3600, bucketId: "five_hour")
        let verdict = BurnVerdict.make(burn: burn, sessionBuckets: [session], now: now)
        XCTAssertEqual(verdict, BurnVerdict(willHit: false, text: "At this pace you won't hit the limit before reset"))
    }

    /// Spec 2026-12-23 UX pass § U2, O5: "limit in ~0m" under "Limit reached" is no news.
    func testAUsedUpWindowIsNotExtrapolated() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let session = Fixture.bucket(id: "five_hour", percent: 100, resetsAt: now.addingTimeInterval(3_600), kind: .session)
        XCTAssertNil(BurnVerdict.make(burn: Fixture.prediction(secondsToLimit: 0), sessionBuckets: [session], now: now))
    }

    /// Spec 2026-12-23 UX pass § U2, S8: a provider's page and the Overview ask the window the pace is
    /// about, not its provider.
    func testAWindowThatIsCurrentIsJudgedWhileItsProviderFails() {
        let now = Date(timeIntervalSince1970: 1_798_034_700)
        func verdict(fed minutes: Double, state: ServiceState = .error) -> String? {
            let claude = Fixture.claudeFedByTheStatusLine(minutesAgo: minutes, now: now, session: 90, state: state)
            return BurnVerdict.make(burn: Fixture.prediction(secondsToLimit: 1_800), for: claude, now: now)?.text
        }
        XCTAssertEqual(verdict(fed: 1), "At this pace, limit in ~30m")
        XCTAssertNil(verdict(fed: 61), "an hour old, the number is last known")
        XCTAssertEqual(verdict(fed: 61, state: .ok), "At this pace, limit in ~30m")
    }

    /// The pace comes from the provider's own readings, and none is recorded while it fails. A
    /// prediction left on screen grows old as one made from old readings does.
    func testAPaceMeasuredTenMinutesAgoIsNoVerdict() {
        let now = Date(timeIntervalSince1970: 1_798_034_700)
        let claude = Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: now, session: 90)
        func verdict(paceRead minutes: Double) -> BurnVerdict? {
            let burn = Fixture.prediction(secondsToLimit: 1_800, readAt: now.addingTimeInterval(-minutes * 60))
            return BurnVerdict.make(burn: burn, for: claude, now: now)
        }
        XCTAssertNotNil(verdict(paceRead: 10))
        XCTAssertNil(verdict(paceRead: 11))
    }

    func testNilWhenPredictionIsStaleOrForAnotherBucket() {
        let now = Date()
        let session = Fixture.bucket(id: "five_hour", percent: 40, resetsAt: now.addingTimeInterval(3600), kind: .session)
        XCTAssertNil(BurnVerdict.make(burn: Fixture.prediction(secondsToLimit: 60, bucketId: "seven_day"), sessionBuckets: [session], now: now))
        XCTAssertNil(BurnVerdict.make(burn: Fixture.prediction(secondsToLimit: 60, bucketId: "five_hour", isStale: true), sessionBuckets: [session], now: now))
    }
}

/// The burn-rate card Overview shows in place of the rings when a provider has no window
/// to draw: its title names the window the prediction is for, its value says what the
/// prediction is. The wording is the pre-hero burn card's, verbatim.
final class OverviewBurnCardTests: XCTestCase {
    func testTheTitleNamesTheWindowItPredicts() {
        XCTAssertEqual(OverviewView.burnTitle(Fixture.bucket(id: "five_hour", label: "5-hour", kind: .session)),
                       "5-hour burn rate")
        XCTAssertEqual(OverviewView.burnTitle(Fixture.bucket(id: "five_hour", label: "Session", kind: .session)),
                       "Session burn rate")
        XCTAssertEqual(OverviewView.burnTitle(nil), "Burn rate")
    }

    func testGrowthWithNoLimitInSightReadsAsStable() {
        XCTAssertEqual(OverviewView.burnValue(Fixture.prediction(secondsToLimit: nil, percentPerMinute: 1)), "Stable")
    }

    func testFlatGrowthReadsAsIdle() {
        XCTAssertEqual(OverviewView.burnValue(Fixture.prediction(secondsToLimit: nil, percentPerMinute: 0)), "Idle")
    }

    func testNoPredictionAtAllSaysSo() {
        XCTAssertEqual(OverviewView.burnValue(nil), "Not enough data")
    }

    /// Spec 2026-12-23 UX pass § U2, O5: the line under the Overview's rings with no verdict.
    func testALimitAlreadyReachedIsNotADuration() {
        let burn = Fixture.prediction(secondsToLimit: 0)
        XCTAssertEqual(OverviewView.burnValue(burn), "Limit reached")
        XCTAssertEqual(OverviewCopy.burnLine(burn: burn, retained: false), "Burn rate: limit reached")
    }

    func testAPredictedLimitKeepsTheOldWording() {
        XCTAssertEqual(OverviewView.burnValue(Fixture.prediction(secondsToLimit: 2 * 3600 + 15 * 60)), "Hit limit in 2h 15m")
    }

    // MARK: - Retained

    func testARetainedProviderBurnsNothing() {
        // The numbers stopped moving with the provider; extrapolating from them
        // would predict a limit the user is not walking towards.
        XCTAssertEqual(
            OverviewView.burnValue(Fixture.prediction(secondsToLimit: 2 * 3600), retained: true),
            "Paused"
        )
        XCTAssertEqual(OverviewView.burnValue(nil, retained: true), "Paused")
    }

    func testALiveProviderStillPredicts() {
        XCTAssertEqual(
            OverviewView.burnValue(Fixture.prediction(secondsToLimit: 2 * 3600), retained: false),
            "Hit limit in 2h"
        )
    }
}
