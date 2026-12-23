import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U5, S33: dollars are written one way, en-US, whatever the Mac's
/// region: they are US-dollar list prices. Every surface that prints a dollar calls these.
final class MoneyCopyTests: XCTestCase {
    func testADollarFigureIsGroupedAndHasItsCents() {
        XCTAssertEqual(MoneyCopy.locale.identifier, "en_US", "never the Mac's")
        XCTAssertEqual(MoneyCopy.cents(1_234.5), "$1,234.50")
        XCTAssertEqual(MoneyCopy.cents(0.42), "$0.42")
        XCTAssertEqual(MoneyCopy.cents(0), "$0.00")
    }

    func testFromTenThousandDollarsTheCentsGo() {
        XCTAssertEqual(MoneyCopy.cents(9_999.99), "$9,999.99")
        XCTAssertEqual(MoneyCopy.cents(9_999.995), "$10,000", "what the cents round to decides, never $10,000.00")
        XCTAssertEqual(MoneyCopy.cents(10_000), "$10,000")
        XCTAssertEqual(MoneyCopy.cents(12_884.93), "$12,885")
    }

    func testAnAmountSomebodyChoseShowsCentsOnlyWhenItHasThem() {
        XCTAssertEqual(MoneyCopy.chosen(500), "$500")
        XCTAssertEqual(MoneyCopy.chosen(2_000), "$2,000")
        XCTAssertEqual(MoneyCopy.chosen(99.5), "$99.50")
    }

    func testAShortFigureIsWholeFromTenDollars() {
        XCTAssertEqual(MoneyCopy.short(6.2), "$6.20")
        XCTAssertEqual(MoneyCopy.short(9.99), "$9.99")
        XCTAssertEqual(MoneyCopy.short(9.995), "$10")
        XCTAssertEqual(MoneyCopy.short(62.4), "$62")
        XCTAssertEqual(MoneyCopy.short(1_358.2), "$1,358")
        XCTAssertEqual(MoneyCopy.whole(1_999.6), "$2,000")
    }

    /// One rounding for every figure, a percent's too. The format alone rounds a half to even.
    func testAHalfGoesAwayFromZeroInCentsAndInWholeDollars() {
        XCTAssertEqual(MoneyCopy.cents(0.125), "$0.13")
        XCTAssertEqual(MoneyCopy.whole(62.5), "$63")
        XCTAssertEqual(MoneyCopy.whole(230.5), "$231")
        XCTAssertEqual(MoneyCopy.short(62.5), "$63")
    }

    func testTheMenuBarsPillIsShortAndStillGrouped() {
        XCTAssertEqual(MoneyCopy.pill(31.7), "$31.7")
        XCTAssertEqual(MoneyCopy.pill(99.95), "$100")
        XCTAssertEqual(MoneyCopy.pill(412.3), "$412")
        XCTAssertEqual(MoneyCopy.pill(1_234.4), "$1,234")
    }

    func testVoiceOverHearsWholeDollars() {
        XCTAssertEqual(MoneyCopy.spoken(31.7), "32 dollars")
        XCTAssertEqual(MoneyCopy.spoken(1), "1 dollar")
        XCTAssertEqual(MoneyCopy.spoken(1_234.4), "1,234 dollars")
    }

    func testAFigureThatIsNoAmountOfMoneyIsADash() {
        for amount in [Double.infinity, -.infinity, .nan, 1e19, 1e308] {
            XCTAssertEqual(MoneyCopy.cents(amount), "$–", "\(amount)")
            XCTAssertEqual(MoneyCopy.whole(amount), "$–", "\(amount)")
            XCTAssertEqual(MoneyCopy.chosen(amount), "$–", "\(amount)")
            XCTAssertEqual(MoneyCopy.short(amount), "$–", "\(amount)")
            XCTAssertEqual(MoneyCopy.pill(amount), "$–", "\(amount)")
            XCTAssertEqual(MoneyCopy.spoken(amount), "– dollars", "\(amount)")
        }
    }
}
