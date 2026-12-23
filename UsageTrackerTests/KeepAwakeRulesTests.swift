import XCTest
@testable import Omelette

/// Spec 2026-10-26 keep awake with the lid closed, § Design › Behaviour ("Timed only":
/// 1 minute to 7 d 23 h 59 min, no indefinitely; "Battery floor": on battery and below 25 %) and
/// § UI (`KeepAwakeRules.duration(days:hours:minutes:)` rejects zero and negatives, brings a
/// total over 7 d 23 h 59 min down to the ceiling; hours and minutes carry over).
final class KeepAwakeRulesTests: XCTestCase {
    func testDaysHoursAndMinutesAddUpToSeconds() {
        XCTAssertEqual(KeepAwakeRules.duration(days: 1, hours: 2, minutes: 3), 93_780)
        XCTAssertEqual(KeepAwakeRules.duration(days: 0, hours: 0, minutes: 1), 60)
    }

    func testZeroIsRefused() {
        XCTAssertNil(KeepAwakeRules.duration(days: 0, hours: 0, minutes: 0))
    }

    func testHoursAndMinutesOverTheirRangeCarryOver() {
        XCTAssertEqual(KeepAwakeRules.duration(days: 0, hours: 30, minutes: 0), 108_000)
        XCTAssertEqual(KeepAwakeRules.duration(days: 0, hours: 0, minutes: 75), 4_500)
        XCTAssertEqual(KeepAwakeRules.duration(days: 6, hours: 24, minutes: 0), 604_800)
    }

    func testANegativeFieldIsRefusedNotClamped() {
        XCTAssertNil(KeepAwakeRules.duration(days: -1, hours: 0, minutes: 5))
        XCTAssertNil(KeepAwakeRules.duration(days: 0, hours: -3, minutes: 0))
    }

    func testSevenDaysIsAcceptedAndAnythingPastTheCeilingIsBroughtDownToItNotRefused() {
        XCTAssertEqual(KeepAwakeRules.duration(days: 7, hours: 0, minutes: 0), 604_800)
        XCTAssertEqual(KeepAwakeRules.duration(days: 7, hours: 23, minutes: 59), 691_140)
        XCTAssertEqual(KeepAwakeRules.duration(days: 7, hours: 23, minutes: 60), 691_140)
        XCTAssertEqual(KeepAwakeRules.duration(days: 8, hours: 0, minutes: 0), 691_140)
        XCTAssertEqual(KeepAwakeRules.duration(days: 9, hours: 0, minutes: 0), 691_140)
        XCTAssertEqual(KeepAwakeRules.duration(days: 6, hours: 23, minutes: 61), 604_860)
        XCTAssertEqual(KeepAwakeRules.duration(days: 7, hours: 23, minutes: 61), 691_140)
    }

    /// The daemon's own check (D4): the privileged side refuses rather than caps.
    func testTheHelperAcceptsOneMinuteToSevenDaysAndNothingElse() {
        XCTAssertTrue(KeepAwakeRules.accepts(duration: 60))
        XCTAssertTrue(KeepAwakeRules.accepts(duration: 604_800))
        XCTAssertTrue(KeepAwakeRules.accepts(duration: 691_140))
        XCTAssertFalse(KeepAwakeRules.accepts(duration: 59.9))
        XCTAssertFalse(KeepAwakeRules.accepts(duration: 691_140.5))
        XCTAssertFalse(KeepAwakeRules.accepts(duration: 0))
        XCTAssertFalse(KeepAwakeRules.accepts(duration: -60))
        XCTAssertFalse(KeepAwakeRules.accepts(duration: .infinity))
        XCTAssertFalse(KeepAwakeRules.accepts(duration: .nan))
    }

    func testARememberedDurationSplitsBackIntoTheThreeFields() {
        XCTAssertEqual(KeepAwakeRules.parts(totalMinutes: 60), KeepAwakeRules.Parts(days: 0, hours: 1, minutes: 0))
        XCTAssertEqual(KeepAwakeRules.parts(totalMinutes: 1_470), KeepAwakeRules.Parts(days: 1, hours: 0, minutes: 30))
        XCTAssertEqual(KeepAwakeRules.parts(totalMinutes: 10_080), KeepAwakeRules.Parts(days: 7, hours: 0, minutes: 0))
    }

    func testARememberedDurationOutsideTheRangeComesBackInsideIt() {
        XCTAssertEqual(KeepAwakeRules.parts(totalMinutes: 0), KeepAwakeRules.Parts(days: 0, hours: 0, minutes: 1))
        XCTAssertEqual(KeepAwakeRules.parts(totalMinutes: 20_000), KeepAwakeRules.Parts(days: 7, hours: 23, minutes: 59))
    }

    func testBelowTwentyFivePercentOnBatteryIsBelowTheFloor() {
        XCTAssertTrue(KeepAwakeRules.isBelowFloor(KeepAwakePower(onBattery: true, percent: 24)))
        XCTAssertFalse(KeepAwakeRules.isBelowFloor(KeepAwakePower(onBattery: true, percent: 25)))
        XCTAssertFalse(KeepAwakeRules.isBelowFloor(KeepAwakePower(onBattery: false, percent: 5)))
    }

    /// § Behaviour › Visible: the app "keeps a local countdown for the deadline".
    func testAnArmedStatePastItsDeadlineReadsAsEndedByTheDeadline() {
        let t0 = Date(timeIntervalSince1970: 1_793_000_000)
        let armed = KeepAwakeState.armed(deadline: t0, floorEnabled: true)
        XCTAssertEqual(KeepAwakeRules.effectiveState(armed, now: t0), .ended(at: t0, reason: .deadline))
        XCTAssertEqual(KeepAwakeRules.effectiveState(armed, now: t0 - 1), armed)
        XCTAssertEqual(KeepAwakeRules.effectiveState(.idle, now: t0), .idle)
        XCTAssertEqual(KeepAwakeRules.effectiveState(.ended(at: t0, reason: .cancelled), now: t0 + 60), .ended(at: t0, reason: .cancelled))
    }

    func testOnlyAnArmedStateBeforeItsDeadlineIsActive() {
        let t0 = Date(timeIntervalSince1970: 1_793_000_000)
        XCTAssertTrue(KeepAwakeRules.isActive(.armed(deadline: t0 + 60, floorEnabled: true), now: t0))
        XCTAssertFalse(KeepAwakeRules.isActive(.armed(deadline: t0 + 60, floorEnabled: true), now: t0 + 60))
        XCTAssertFalse(KeepAwakeRules.isActive(.idle, now: t0))
        XCTAssertFalse(KeepAwakeRules.isActive(.ended(at: t0, reason: .deadline), now: t0))
    }

    /// Spec 2026-12-23 backlog closure, P2 A4: the uptime timer's delay is the wall timer's, and
    /// no tick is ever due later than a minute, so a clock set back between the service's decision
    /// and the timer's arming cannot stretch it.
    func testATickIsDueWhenAskedAndNeverLaterThanAMinute() {
        let t0 = Date(timeIntervalSince1970: 1_793_000_000)
        XCTAssertEqual(KeepAwakeRules.tickDelay(until: t0 + 30, now: t0), 30)
        XCTAssertEqual(KeepAwakeRules.tickDelay(until: t0 + 60, now: t0), 60)
        XCTAssertEqual(KeepAwakeRules.tickDelay(until: t0, now: t0), 0)
        XCTAssertEqual(KeepAwakeRules.tickDelay(until: t0 - 5, now: t0), 0, "an overdue tick comes at once")
        XCTAssertEqual(KeepAwakeRules.tickDelay(until: t0 + 60, now: t0 - 3_600), 60, "the clock went back an hour")
    }

    /// Spec 2026-12-23 backlog closure, P2 K3: the time left on a reply's deadline, as a number
    /// every conversion takes.
    func testTheTimeLeftIsBetweenNothingAndTheLongestMode() {
        let cases: [(TimeInterval, TimeInterval)] = [
            (-5, 0), (0, 0), (0.5, 0.5), (90, 90), (691_140, 691_140), (691_141, 691_140),
            (1e12, 691_140), (1e300, 691_140), (.infinity, 691_140), (-.infinity, 0), (.nan, 0),
        ]
        for (seconds, left) in cases {
            XCTAssertEqual(KeepAwakeRules.timeLeft(seconds), left, "\(seconds)")
        }
    }
}
