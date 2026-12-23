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

    /// The steppers stay inside the bounds; `defaults write` does not. A final warning at 1 would call
    /// every window "almost at the limit", and one at 100000 would never come.
    func testAStoredFinalWarningIsReadIntoItsBounds() {
        for (stored, read) in [(-5, 80), (1, 80), (79, 80), (80, 80), (81, 81), (95, 95), (98, 98), (99, 99), (100, 99), (100_000, 99)] {
            XCTAssertEqual(WarningThresholds.final(stored: stored), read, "stored \(stored)")
        }
    }

    func testAStoredFirstWarningIsReadIntoItsBoundsAndBelowTheFinalOne() {
        for (stored, read) in [(-5, 50), (49, 50), (50, 50), (51, 51), (83, 83), (89, 89), (90, 90), (91, 90), (100_000, 90)] {
            XCTAssertEqual(WarningThresholds.first(stored: stored, final: 95), read, "stored \(stored)")
        }
        XCTAssertEqual(WarningThresholds.first(stored: 80, final: 1), 75, "the final one in force is 80")
        XCTAssertEqual(WarningThresholds.first(stored: 90, final: 100_000), 90)
        for stored in [-5, 1, 50, 80, 90, 100_000] {
            for final in [-5, 1, 80, 85, 99, 100_000] {
                XCTAssertLessThan(
                    WarningThresholds.first(stored: stored, final: final), WarningThresholds.final(stored: final),
                    "\(stored) and \(final)"
                )
            }
        }
    }

    /// The numbers come from the preferences, which `defaults write` reaches too.
    func testANumberFromOutsideTheBoundsGivesARangeAllTheSame() {
        XCTAssertEqual(WarningThresholds.firstRange(final: 20), 50...50)
        XCTAssertEqual(WarningThresholds.firstRange(final: 400), 50...90)
        XCTAssertEqual(WarningThresholds.finalRange(first: 150), 99...99)
        XCTAssertEqual(WarningThresholds.finalRange(first: -5), 80...99)
    }
}
