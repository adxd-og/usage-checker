import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass, § Rules for every package ("a rule test that computes the WCAG ratio
/// from the token values on the flat backgrounds the review used") and § U6, S3, S4, S5.
final class OMContrastTests: XCTestCase {
    /// The review's three grounds: the island's black, and a card on the window in each appearance.
    /// The window itself stands beside them, where Settings and the tour set words with no card.
    private enum Ground: CaseIterable {
        case island, darkCard, lightCard, darkWindow, lightWindow

        var scheme: ColorScheme {
            switch self {
            case .island, .darkCard, .darkWindow: .dark
            case .lightCard, .lightWindow: .light
            }
        }

        var colour: OMRGBA {
            let window = OMPalette.rgba(.windowTint, scheme: scheme)
                .composited(over: OMPalette.rgba(.windowBase, scheme: scheme))
            switch self {
            case .island: return .black(1)
            case .darkWindow, .lightWindow: return window
            case .darkCard, .lightCard: return OMPalette.rgba(.contentFill, scheme: scheme).composited(over: window)
            }
        }
    }

    /// `strength` is the opacity a view lays over the token's own.
    private func ratio(_ token: OMColorToken, on ground: Ground, strength: Double = 1) -> Double {
        let ink = OMPalette.rgba(token, scheme: ground.scheme)
        return OMRGBA.contrastRatio(
            ink.withOpacity(ink.opacity * strength).composited(over: ground.colour), ground.colour
        )
    }

    // MARK: - S3

    func testEveryInkForWordsReadsOnEveryGround() {
        let inks: [OMColorToken] = [.text, .secondary, .accentText, .okText, .warningText, .criticalText]
        for ink in inks {
            for ground in Ground.allCases {
                XCTAssertGreaterThanOrEqual(ratio(ink, on: ground), 4.5, "\(ink) on \(ground)")
            }
        }
    }

    /// The review's two figures, from the same arithmetic: why a tone is no ink on a light card.
    func testTheTonesThemselvesDoNotReadOnALightCard() {
        XCTAssertEqual(ratio(.warning, on: .lightCard), 2.15, accuracy: 0.01)
        XCTAssertEqual(ratio(.critical, on: .lightCard), 3.46, accuracy: 0.01)
    }

    // MARK: - S5

    /// 3:1 is WCAG's floor for a mark that says something, a focus ring among them.
    func testTheFocusRingShowsOnEveryGround() {
        for ground in Ground.allCases {
            XCTAssertGreaterThanOrEqual(ratio(.focusRing, on: ground), 3, "\(ground)")
        }
    }

    // MARK: - S4

    func testALastKnownNumberIsDimmedAndStillReads() {
        XCTAssertEqual(OMDimming.strength(dimmed: false), 1)
        XCTAssertEqual(OMDimming.strength(dimmed: true), OMDimming.lastKnown)
        XCTAssertLessThan(OMDimming.lastKnown, 0.7, "a last-known number must not pass for a live one")
        for ground in Ground.allCases {
            XCTAssertGreaterThanOrEqual(ratio(.text, on: ground, strength: OMDimming.lastKnown), 4.5, "\(ground)")
        }
    }

    /// A view says how strong the numbers in it are; the gauges and figures read it, words do not.
    func testFiguresAreAtFullStrengthUntilAViewSaysOtherwiseAndAnInnerValueReplacesAnOuter() {
        var values = EnvironmentValues()
        XCTAssertEqual(values.omFigureStrength, 1)
        values.omFigureStrength = OMDimming.lastKnown
        XCTAssertEqual(values.omFigureStrength, OMDimming.lastKnown)
        values.omFigureStrength = 1
        XCTAssertEqual(values.omFigureStrength, 1, "the inner view's own, not a share of the outer's")
    }

    /// Why only a figure in the text colour is dimmed: a caption, or a warning's ink, dimmed the
    /// same way falls under the floor on a light card.
    func testACaptionOrAWarningDimmedTheSameWayWouldNotRead() {
        for ink in [OMColorToken.secondary, .warningText, .criticalText] {
            XCTAssertLessThan(ratio(ink, on: .lightCard, strength: OMDimming.lastKnown), 4.5, "\(ink)")
        }
    }

    /// A figure a row sets in the secondary ink ("$12.40 / $50" on a provider's page): dimmed, that
    /// ink is 2.6:1 on a light card, so a last-known one is the text ink at the others' strength.
    func testAFigureInTheSecondaryInkIsDimmedInTheTextInk() {
        let live = OMDimming.secondaryFigure(strength: 1)
        let old = OMDimming.secondaryFigure(strength: OMDimming.lastKnown)
        XCTAssertEqual(live, OMFigureInk(token: .secondary, strength: 1))
        XCTAssertEqual(old, OMFigureInk(token: .text, strength: OMDimming.lastKnown))
        for ground in Ground.allCases {
            for ink in [live, old] {
                XCTAssertGreaterThanOrEqual(ratio(ink.token, on: ground, strength: ink.strength), 4.5, "\(ink) on \(ground)")
            }
        }
    }
}
