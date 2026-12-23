import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U5, S31: one way to write a length of time, compact and aloud, and
/// one "ago". Every surface that prints a duration calls these.
final class DurationCopyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_034_700)

    private func ago(_ seconds: TimeInterval) -> String {
        DurationCopy.ago(now.addingTimeInterval(-seconds), now: now)
    }

    func testALengthReadsInItsTwoLargestUnits() {
        XCTAssertEqual(DurationCopy.compact(2 * 3_600 + 5 * 60), "2h 5m")
        XCTAssertEqual(DurationCopy.compact(2 * 3_600 + 5 * 60 + 59), "2h 5m", "rounded down")
        XCTAssertEqual(DurationCopy.compact(45 * 60), "45m")
        XCTAssertEqual(DurationCopy.compact(2 * 86_400 + 4 * 3_600 + 59 * 60), "2d 4h")
    }

    func testAUnitWithNothingInItIsLeftOut() {
        XCTAssertEqual(DurationCopy.compact(2 * 3_600), "2h")
        XCTAssertEqual(DurationCopy.compact(3 * 86_400), "3d")
        XCTAssertEqual(DurationCopy.compact(86_400 + 5 * 60), "1d", "the minutes are not the second unit of a day")
    }

    func testDaysStartAtTwentyFourHours() {
        XCTAssertEqual(DurationCopy.compact(86_399), "23h 59m")
        XCTAssertEqual(DurationCopy.compact(86_400), "1d")
        XCTAssertEqual(DurationCopy.compact(26 * 3_600), "1d 2h")
    }

    func testUnderAMinuteIsAMinuteAndNothingLeftIsZero() {
        XCTAssertEqual(DurationCopy.compact(0.5), "1m")
        XCTAssertEqual(DurationCopy.compact(59), "1m")
        XCTAssertEqual(DurationCopy.compact(0), "0m")
        XCTAssertEqual(DurationCopy.compact(-90), "0m")
    }

    func testASurfaceAsksForMoreOrFewerUnits() {
        let longest: TimeInterval = 691_140
        XCTAssertEqual(DurationCopy.compact(longest, units: 3), "7d 23h 59m")
        XCTAssertEqual(DurationCopy.compact(longest), "7d 23h")
        XCTAssertEqual(DurationCopy.compact(longest, units: 1), "7d")
    }

    func testOneUnitCountsSecondsBelowAMinuteAndNeverReadsZero() {
        XCTAssertEqual(DurationCopy.single(0.2), "1s")
        XCTAssertEqual(DurationCopy.single(40), "40s")
        XCTAssertEqual(DurationCopy.single(59.9), "59s")
        XCTAssertEqual(DurationCopy.single(60), "1m")
        XCTAssertEqual(DurationCopy.single(3_599), "59m")
        XCTAssertEqual(DurationCopy.single(3_600), "1h")
        XCTAssertEqual(DurationCopy.single(3 * 86_400 + 3_600), "3d")
    }

    func testAnAgoIsOneUnitFromSecondsToDays() {
        XCTAssertEqual(ago(4.9), "just now")
        XCTAssertEqual(ago(5), "5s ago")
        XCTAssertEqual(ago(250), "4m ago")
        XCTAssertEqual(ago(3_900), "1h ago")
        XCTAssertEqual(ago(26 * 3_600), "1d ago")
        XCTAssertEqual(ago(3 * 86_400), "3d ago")
    }

    func testAClockBehindTheDateIsJustNow() {
        XCTAssertEqual(ago(-3_600), DurationCopy.justNow)
    }

    func testALengthReadAloudSpellsItsUnits() {
        XCTAssertEqual(DurationCopy.spoken(2 * 3_600 + 5 * 60), "2 hours 5 minutes")
        XCTAssertEqual(DurationCopy.spoken(3_600), "1 hour")
        XCTAssertEqual(DurationCopy.spoken(60), "1 minute")
        XCTAssertEqual(DurationCopy.spoken(26 * 3_600), "1 day 2 hours")
        XCTAssertEqual(DurationCopy.spoken(90 * 60, units: 1), "1 hour")
        XCTAssertEqual(DurationCopy.spoken(30), "less than a minute")
    }

    func testALengthNoIntegerHoldsIsPrintedAndStopsNothing() {
        XCTAssertEqual(DurationCopy.compact(.nan), "0m")
        XCTAssertEqual(DurationCopy.compact(-.infinity), "0m")
        XCTAssertEqual(DurationCopy.compact(1e300), DurationCopy.compact(.infinity))
        XCTAssertTrue(DurationCopy.single(.greatestFiniteMagnitude).hasSuffix("d"))
        XCTAssertEqual(DurationCopy.ago(Date(timeIntervalSince1970: .nan), now: now), "just now")
        XCTAssertEqual(DurationCopy.spoken(.nan), "less than a minute")
    }
}
