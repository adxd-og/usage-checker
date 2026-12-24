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
}
