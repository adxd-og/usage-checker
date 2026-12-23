import XCTest
@testable import Omelette

/// The one place in the codebase allowed to write `100 - x`. Spec
/// `2026-09-10-remaining-mode-design.md` § "One rule".
final class PercentDisplayTests: XCTestCase {
    func testUsedModeDrawsTheNumberItIsGiven() {
        XCTAssertEqual(PercentDisplay.shown(37, mode: .used), 37)
        XCTAssertEqual(PercentDisplay.percentText(37, mode: .used), "37%")
    }

    func testRemainingModeDrawsTheComplement() {
        XCTAssertEqual(PercentDisplay.shown(37, mode: .remaining), 63)
        XCTAssertEqual(PercentDisplay.percentText(37, mode: .remaining), "63%")
    }

    func testAWindowPastItsLimitHasNothingLeftRatherThanLessThanNothing() {
        // A spend limit reports 137%. "−37% left" is not a thing to put on a ring.
        XCTAssertEqual(PercentDisplay.shown(137, mode: .used), 100)
        XCTAssertEqual(PercentDisplay.shown(137, mode: .remaining), 0)
        XCTAssertEqual(PercentDisplay.percentText(137, mode: .remaining), "0%")
    }

    func testANegativeReadingIsAnUntouchedWindow() {
        XCTAssertEqual(PercentDisplay.shown(-3, mode: .used), 0)
        XCTAssertEqual(PercentDisplay.shown(-3, mode: .remaining), 100)
    }

    func testEachHalfRoundsOnItsOwnValue() {
        // 37.5 used rounds to 38; 62.5 left rounds to 63. Two correct roundings of
        // two different numbers — pinned so nobody "fixes" one into the other.
        XCTAssertEqual(PercentDisplay.percentText(37.5, mode: .used), "38%")
        XCTAssertEqual(PercentDisplay.percentText(37.5, mode: .remaining), "63%")
    }

    func testTheMenuBarGetsDigitsWithNoPercentSign() {
        XCTAssertEqual(PercentDisplay.bareNumber(37, mode: .used), "37")
        XCTAssertEqual(PercentDisplay.bareNumber(37, mode: .remaining), "63")
    }

    func testTheSuffixIsTheWordThatSpellsTheNumberOut() {
        XCTAssertEqual(PercentDisplay.suffix(mode: .used), "used")
        XCTAssertEqual(PercentDisplay.suffix(mode: .remaining), "left")
    }

    func testOnlyRemainingSpellsItselfOutInPlainText() {
        // "42%" has meant used since 1.0 and scripts grep for it; a bare "58%" in
        // remaining mode would be a lie, so that half carries the word.
        XCTAssertEqual(PercentDisplay.percentPhrase(42, mode: .used), "42%")
        XCTAssertEqual(PercentDisplay.percentPhrase(42, mode: .remaining), "58% left")
    }

    /// Spec 2026-12-23 UX pass § U2, O7 and S13: a sentence read away from any gauge carries its
    /// word in both directions. The CLI's `percentPhrase` keeps the bare form.
    func testAWordedPercentSaysWhichWayItCounts() {
        XCTAssertEqual(PercentDisplay.worded(81.6, mode: .used), "82% used")
        XCTAssertEqual(PercentDisplay.worded(81.6, mode: .remaining), "18% left")
        XCTAssertEqual(PercentDisplay.worded(104, mode: .used), "104% used")
        XCTAssertEqual(PercentDisplay.worded(104, mode: .remaining), "0% left")
        XCTAssertEqual(PercentDisplay.percentPhrase(81.6, mode: .used), "82%")
    }

    func testVoiceOverAlwaysHearsTheWord() {
        XCTAssertEqual(PercentDisplay.spoken(42, mode: .used), "42 percent used")
        XCTAssertEqual(PercentDisplay.spoken(42, mode: .remaining), "58 percent left")
    }

    func testThePaceMarkerMirrorsSoTheComparisonSurvives() {
        XCTAssertEqual(PercentDisplay.pace(0.25, mode: .used), 0.25)
        XCTAssertEqual(PercentDisplay.pace(0.25, mode: .remaining), 0.75)
    }

    func testNoResetTimeMeansNoPaceMarkerInEitherMode() {
        XCTAssertNil(PercentDisplay.pace(nil, mode: .used))
        XCTAssertNil(PercentDisplay.pace(nil, mode: .remaining))
    }

    func testAPaceFractionOutsideTheWindowIsClamped() {
        XCTAssertEqual(PercentDisplay.pace(1.4, mode: .used), 1)
        XCTAssertEqual(PercentDisplay.pace(1.4, mode: .remaining), 0)
        XCTAssertEqual(PercentDisplay.pace(-0.2, mode: .remaining), 1)
    }

    func testTheModeIsCodableSoItCanRideInAFile() throws {
        let data = try JSONEncoder().encode(PercentDisplay.Mode.remaining)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "\"remaining\"")
        XCTAssertEqual(try JSONDecoder().decode(PercentDisplay.Mode.self, from: data), .remaining)
    }

    // MARK: - A number no integer holds (spec 2026-12-23 § P3, A)

    func testAWholePercentIsPrintedAsSentUpToAHighestAndNeverTraps() {
        let cases: [(percent: Double, text: String)] = [
            (42, "42%"), (41.6, "42%"), (104, "104%"), (9_999, "9999%"),
            (9_999.6, "9999%+"), (10_000, "9999%+"), (1e19, "9999%+"), (1e308, "9999%+"),
            (0, "0%"), (-0.4, "0%"), (-3, "0%"), (-1e308, "0%"),
            (.infinity, "–"), (-.infinity, "–"), (.nan, "–"),
        ]
        for one in cases {
            XCTAssertEqual(PercentDisplay.wholePercent(one.percent), one.text, "\(one.percent)")
        }
    }

    /// Spec 2026-12-23 UX pass § U5, S32: no space before the sign, here as everywhere.
    func testAPercentToOneDecimalHasNoSpaceBeforeItsSign() {
        XCTAssertEqual(PercentDisplay.tenths(4.2), "4.2%")
        XCTAssertEqual(PercentDisplay.tenths(5), "5.0%")
        XCTAssertEqual(PercentDisplay.tenths(1, dropsZero: true), "1%")
        XCTAssertEqual(PercentDisplay.tenths(1.4, dropsZero: true), "1.4%")
        XCTAssertEqual(PercentDisplay.tenths(.nan), "–")
        XCTAssertEqual(PercentDisplay.tenths(.infinity), "–")
    }

    /// One rounding for every figure: a half goes away from zero.
    func testAHalfGoesAwayFromZeroInAPercent() {
        XCTAssertEqual(PercentDisplay.wholePercent(72.5), "73%")
        XCTAssertEqual(PercentDisplay.tenths(0.25), "0.3%")
        XCTAssertEqual(PercentDisplay.tenths(12.25), "12.3%")
    }

    func testThePhraseCountingUpPrintsTheSameTextAndCountingDownStaysClamped() {
        XCTAssertEqual(PercentDisplay.percentPhrase(104, mode: .used), "104%")
        XCTAssertEqual(PercentDisplay.percentPhrase(1e308, mode: .used), "9999%+")
        XCTAssertEqual(PercentDisplay.percentPhrase(.infinity, mode: .used), "–")
        XCTAssertEqual(PercentDisplay.percentPhrase(1e308, mode: .remaining), "0% left")
    }
}
