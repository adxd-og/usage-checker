import SwiftUI
import XCTest
@testable import Omelette

/// Liquid-glass redesign spec § Design → Tokens: "ok — gauges, On track". Every gauge has the
/// same three bands and takes their colours from the tokens, the menu bar's, the widget's and
/// the calendar's too (spec 2026-12-23 UX pass § U6, S39).
final class OMGaugeToneTests: XCTestCase {
    func testTheBandsSplitAtSeventyAndNinety() {
        XCTAssertEqual(OMGaugeTone.forUsed(0), .ok)
        XCTAssertEqual(OMGaugeTone.forUsed(69.9), .ok)
        XCTAssertEqual(OMGaugeTone.forUsed(70), .warning)
        XCTAssertEqual(OMGaugeTone.forUsed(89.9), .warning)
        XCTAssertEqual(OMGaugeTone.forUsed(90), .critical)
        XCTAssertEqual(OMGaugeTone.forUsed(137), .critical)
    }

    func testEveryGaugeInTheAppDrawsTheSamePalette() {
        for percent in stride(from: 0.0, through: 100.0, by: 0.5) {
            XCTAssertEqual(usageStatusColor(percent), OMGaugeTone.forUsed(percent).fill, "\(percent)")
        }
    }

    func testFillsAreTheOkWarningAndCriticalTokens() {
        XCTAssertEqual(OMGaugeTone.ok.fill, .ok)
        XCTAssertEqual(OMGaugeTone.warning.fill, .warning)
        XCTAssertEqual(OMGaugeTone.critical.fill, .critical)
    }

    func testWordsInABandsColourTakeItsInk() {
        XCTAssertEqual(OMGaugeTone.ok.text, .okText)
        XCTAssertEqual(OMGaugeTone.warning.text, .warningText)
        XCTAssertEqual(OMGaugeTone.critical.text, .criticalText)
    }
}
