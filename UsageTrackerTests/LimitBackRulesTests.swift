import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: when a used-up limit of Claude's is back.
final class LimitBackRulesTests: XCTestCase {
    /// On the minute, so that whole minutes from it stay whole.
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(
        _ kind: String?, _ percent: Double, minutes: Double?, bonus: Bool = false
    ) -> LimitBackRules.Window {
        LimitBackRules.Window(
            percent: percent, resetsAt: minutes.map { now.addingTimeInterval($0 * 60) }, kind: kind, isBonusPool: bonus
        )
    }

    private func minutes(_ windows: [LimitBackRules.Window]) -> Double? {
        LimitBackRules.back(windows, now: now).map { $0.timeIntervalSince(now) / 60 }
    }

    func testAFullSessionSaysWhenItIsBack() {
        XCTAssertEqual(minutes([window("session", 100, minutes: 160), window("weekly", 60, minutes: 5_000)]), 160)
    }

    func testTheLaterOfTheSessionAndTheWeekDecides() {
        XCTAssertEqual(minutes([window("session", 100, minutes: 160), window("weekly", 100, minutes: 5_000)]), 5_000)
    }

    func testAModelsOwnWindowCountsOnlyWithoutThoseTwo() {
        let model = window("modelSpecific", 100, minutes: 9_000)
        XCTAssertEqual(minutes([window("session", 100, minutes: 160), model]), 160)
        XCTAssertEqual(minutes([window("session", 40, minutes: 160), model]), 9_000)
        XCTAssertEqual(minutes([window(nil, 100, minutes: 30)]), 30, "a window of no known kind is the last to ask")
    }

    func testAWindowThatIsNotFullOrHasNoResetToComeSaysNothing() {
        XCTAssertNil(minutes([window("session", 99.4, minutes: 160)]))
        XCTAssertNil(minutes([window("session", 99.6, minutes: 160)]), "that limit still lets a turn through")
        XCTAssertEqual(minutes([window("session", 100, minutes: 160), window("weekly", 99.6, minutes: 5_000)]), 160)
        XCTAssertNil(minutes([window("session", .nan, minutes: 160)]))
        XCTAssertNil(minutes([window("session", 100, minutes: -1)]))
        XCTAssertNil(minutes([window("session", 100, minutes: nil)]))
        XCTAssertNil(minutes([window("weekly", 100, minutes: 160, bonus: true)]))
        XCTAssertNil(LimitBackRules.back(
            [LimitBackRules.Window(percent: 100, resetsAt: .distantFuture, kind: "weekly", isBonusPool: false)], now: now
        ))
        XCTAssertNil(minutes([]))
    }

    /// Claude's reset time moves by a fraction of a second between polls, and the row must not
    /// republish the list for it.
    func testTheTimeIsToTheMinute() {
        for seconds in [-0.6, 0, 0.4] {
            let reading = LimitBackRules.Window(
                percent: 100, resetsAt: now.addingTimeInterval(160 * 60 + seconds), kind: "session", isBonusPool: false
            )
            XCTAssertEqual(LimitBackRules.back([reading], now: now), now.addingTimeInterval(160 * 60))
        }
    }

    func testOnlyClaudesWindowsAreAsked() {
        func snapshot(_ id: String) -> UsageSnapshot {
            let full = Fixture.bucket(
                id: "five_hour", percent: 100, resetsAt: now.addingTimeInterval(160 * 60), kind: .session
            )
            return UsageSnapshot(
                services: [Fixture.snapshot(id: id, buckets: [full], at: now)], fetchedAt: now, isStale: false, lastError: nil
            )
        }
        XCTAssertEqual(AppState.claudeLimitReset(in: snapshot("claude"), now: now), now.addingTimeInterval(160 * 60))
        XCTAssertNil(AppState.claudeLimitReset(in: snapshot("codex"), now: now))
        XCTAssertNil(AppState.claudeLimitReset(in: .empty, now: now))
    }
}
