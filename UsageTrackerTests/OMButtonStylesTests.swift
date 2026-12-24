import XCTest
@testable import Omelette

/// Liquid-glass redesign spec § Principles 1–2: glass on buttons, and "the only filled
/// control is the primary action (Allow)". Values from `Main.dc.html`: Allow and Deny
/// 28 pt, the footer's buttons 32 pt.
final class OMButtonStylesTests: XCTestCase {
    func testAllowIsTheYolkFillWithADarkLabelAndATopLight() {
        XCTAssertEqual(OMButtonRules.accentFill, .accent)
        XCTAssertEqual(OMButtonRules.accentLabel, .onAccent)
        XCTAssertEqual(OMButtonRules.accentHighlight, .white(0.45))
    }

    func testEveryOtherButtonStandsOnTheControlTrackGlass() {
        XCTAssertEqual(OMButtonRules.capsuleSurface, .controlTrack)
        XCTAssertEqual(OMButtonRules.capsuleLabel, .text)
    }

    func testRowButtonsAreTwentyEightPointsAndFooterButtonsThirtyTwo() {
        XCTAssertEqual(OMButtonRules.height(.small), 28)
        XCTAssertEqual(OMButtonRules.height(.regular), 32)
    }

    func testPaddingsAreTheMockups() {
        XCTAssertEqual(OMButtonRules.leadingPadding(.small, accent: true), 18)
        XCTAssertEqual(OMButtonRules.trailingPadding(.small, accent: true), 18)
        XCTAssertEqual(OMButtonRules.leadingPadding(.small, accent: false), 16)
        XCTAssertEqual(OMButtonRules.trailingPadding(.small, accent: false), 16)
        XCTAssertEqual(OMButtonRules.leadingPadding(.regular, accent: false), 12)
        XCTAssertEqual(OMButtonRules.trailingPadding(.regular, accent: false), 14)
    }

    func testTypeAndIconSizes() {
        XCTAssertEqual(OMButtonRules.fontSize, 12.5)
        XCTAssertEqual(OMButtonRules.iconSize, 15)
        XCTAssertEqual(OMButtonRules.iconSpacing, 7)
    }

    /// Spec 2026-12-23 UX pass § U6, S34: "the agent chevron, the unused-windows toggle and the floating
    /// window's close mark get a 24 pt target with the glyph unchanged", and the "i" beside a row in
    /// Settings with them.
    func testASmallMarkAnswersInTwentyFourPoints() {
        XCTAssertEqual(OMHitTarget.minimum, 24)
        for side in [OMAgentRow.chevronSide, FloatingMiniLayout.closeSize, SettingsHelpRules.symbolSize] {
            let outset = OMHitTarget.outset(around: side)
            XCTAssertEqual(side + 2 * outset.width, 24)
            XCTAssertEqual(side + 2 * outset.height, 24)
        }
        XCTAssertEqual(OMHitTarget.outset(around: 32), .zero, "a mark that is large enough gets no more")
    }

    /// The gap before the chevron is the summary's: past it a click would open the row's details
    /// instead of going to the session.
    func testTheChevronsTargetStopsAtTheSummary() {
        XCTAssertLessThanOrEqual(OMHitTarget.outset(around: OMAgentRow.chevronSide).width, OMSpacing.xs)
    }

    func testTheFloatingWindowsCloseMarkIsCalledClose() {
        XCTAssertEqual(FloatingMiniLayout.closeLabel, "Close")
    }
}
