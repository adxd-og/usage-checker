import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2, O32: the first warning cannot be set at or above the final one,
/// nor the final at or below the first.
final class WarningThresholdsTests: XCTestCase {
    /// The bounds and the steps are 2.x's.
    func testTheBoundsAreThe2xOnes() {
        XCTAssertEqual(WarningThresholds.firstBounds, 50...90)
        XCTAssertEqual(WarningThresholds.firstStep, 5)
        XCTAssertEqual(WarningThresholds.finalBounds, 80...99)
        XCTAssertEqual(WarningThresholds.finalStep, 1)
    }

    func testTheFirstWarningStopsAtTheLastStepBelowTheFinalOne() {
        XCTAssertEqual(WarningThresholds.firstRange(final: 95), 50...90)
        XCTAssertEqual(WarningThresholds.firstRange(final: 91), 50...90)
        XCTAssertEqual(WarningThresholds.firstRange(final: 90), 50...85)
        XCTAssertEqual(WarningThresholds.firstRange(final: 86), 50...85)
        XCTAssertEqual(WarningThresholds.firstRange(final: 80), 50...75)
    }

    func testTheFinalWarningStopsAboveTheFirst() {
        XCTAssertEqual(WarningThresholds.finalRange(first: 50), 80...99)
        XCTAssertEqual(WarningThresholds.finalRange(first: 75), 80...99)
        XCTAssertEqual(WarningThresholds.finalRange(first: 80), 81...99)
        XCTAssertEqual(WarningThresholds.finalRange(first: 90), 91...99)
    }

    /// 4.4.0's steppers could cross the two. The final one stands.
    func testAPairStoredCrossedLowersTheFirst() {
        XCTAssertEqual(WarningThresholds.first(stored: 90, final: 85), 80)
        XCTAssertEqual(WarningThresholds.first(stored: 80, final: 80), 75)
        XCTAssertEqual(WarningThresholds.first(stored: 80, final: 95), 80)
    }

    /// What a page shows after a pair that was stored crossed is put right: a step of the final
    /// warning leaves the first where it is.
    func testAStepOfTheFinalWarningLeavesAHealedFirstWhereItIs() {
        let healed = WarningThresholds.first(stored: 90, final: 85)
        for final in WarningThresholds.finalRange(first: healed) {
            XCTAssertEqual(WarningThresholds.first(stored: healed, final: final), 80, "final at \(final)")
        }
        XCTAssertEqual(WarningThresholds.first(stored: 90, final: 91), 90, "left as stored, the first would have jumped")
    }

    /// The numbers come from the preferences, which `defaults write` reaches too.
    func testANumberFromOutsideTheBoundsGivesARangeAllTheSame() {
        XCTAssertEqual(WarningThresholds.firstRange(final: 20), 50...50)
        XCTAssertEqual(WarningThresholds.firstRange(final: 400), 50...90)
        XCTAssertEqual(WarningThresholds.finalRange(first: 150), 99...99)
        XCTAssertEqual(WarningThresholds.finalRange(first: -5), 80...99)
    }
}
