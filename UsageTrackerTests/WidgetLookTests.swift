import AppKit
import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U4: no text in the widget under 10 pt (finding S35: the small
/// widget named its window at 8 pt, the resets and "Updated" were 9 pt), and every line of words
/// in a colour that can be read. The extension is its own module; these rules live in a file the
/// app compiles too.
final class WidgetLookTests: XCTestCase {
    func testNoTextInTheWidgetIsUnderTenPoints() {
        XCTAssertEqual(WidgetText.floor, 10)
        for text in WidgetText.allCases {
            XCTAssertGreaterThanOrEqual(text.size, 10, "\(text)")
        }
    }

    func testAHeadlineThatShrinksToFitStaysAboveTheFloor() {
        XCTAssertGreaterThanOrEqual(WidgetText.smallPercent.size * WidgetText.headlineScale, 10)
        XCTAssertGreaterThanOrEqual(WidgetText.smallSpend.size * WidgetText.headlineScale, 10)
    }

    func testOnlyTheTextUnderTheFloorGrew() {
        let sizes: [(WidgetText, CGFloat)] = [
            // 8 and 9 before.
            (.smallWindow, 10), (.note, 10),
            // As they were.
            (.smallName, 10), (.smallPercent, 34), (.smallSpend, 20),
            (.headerName, 13), (.headerPlan, 11),
            (.windowLabel, 11), (.compactWindowLabel, 10),
            (.windowFigure, 12), (.compactWindowFigure, 11),
            (.spend, 12), (.compactSpend, 10),
            (.messageName, 12), (.messageBody, 10), (.messageAlone, 12),
        ]
        XCTAssertEqual(sizes.count, WidgetText.allCases.count)
        for (text, size) in sizes { XCTAssertEqual(text.size, size, "\(text)") }
    }

    // MARK: - Colour

    func testEachLineTakesItsColour() {
        let primary: [WidgetText] = [
            .smallPercent, .smallSpend, .headerName, .windowFigure, .compactWindowFigure, .messageName,
        ]
        for text in WidgetText.allCases {
            let ink: WidgetInk = primary.contains(text) ? .primary : .secondary
            XCTAssertEqual(text.ink, ink, "\(text)")
        }
    }

    func testTheLinesOfWordsKeepFourAndAHalfToOneInLightAndInDark() {
        // The widget's ground is a material over the desktop, which no rule can know. These are
        // the flat grounds of the spec's contrast rule and two greys near the material's own.
        func card(_ scheme: ColorScheme) -> OMRGBA {
            let window = OMPalette.rgba(.windowTint, scheme: scheme)
                .composited(over: OMPalette.rgba(.windowBase, scheme: scheme))
            return OMPalette.rgba(.contentFill, scheme: scheme).composited(over: window)
        }
        func grey(_ level: Double) -> OMRGBA { OMRGBA(red: level, green: level, blue: level) }
        let grounds: [(String, ColorScheme, OMRGBA)] = [
            ("light card", .light, card(.light)), ("light grey", .light, grey(0.96)),
            ("dark card", .dark, card(.dark)), ("dark grey", .dark, grey(0.12)), ("black", .dark, grey(0)),
        ]
        XCTAssertEqual(WidgetText.note.ink, .secondary)
        for (name, scheme, ground) in grounds {
            let ink = OMPalette.rgba(WidgetInk.secondaryToken, scheme: scheme).composited(over: ground)
            XCTAssertGreaterThanOrEqual(OMRGBA.contrastRatio(ink, ground), 4.5, name)
        }
    }

    // MARK: - Last known

    /// Spec 2026-12-23 UX pass § U6, S4: the dollars of an account without windows are set in the
    /// secondary ink, which dimmed cannot be read; old, they take the app's own ink for such a figure.
    func testOldDollarsInTheSecondaryInkTakeTheTextInk() {
        let dollars: [WidgetText] = [.spend, .compactSpend]
        for text in WidgetText.allCases {
            XCTAssertEqual(text.ink(dimmed: false), text.ink, "\(text)")
            XCTAssertEqual(text.ink(dimmed: true), dollars.contains(text) ? WidgetInk.text : text.ink, "\(text)")
        }
        for text in dollars {
            XCTAssertEqual(
                OMFigureInk(token: WidgetInk.textToken, strength: text.opacity(dimmed: true)),
                OMDimming.secondaryFigure(strength: OMDimming.lastKnown), "\(text)"
            )
        }
    }

    func testOnlyFiguresGiveWayWhenTheNumbersAreOld() {
        let figures: [WidgetText] = [
            .smallPercent, .smallSpend, .windowFigure, .compactWindowFigure, .spend, .compactSpend,
        ]
        for text in WidgetText.allCases {
            XCTAssertEqual(text.opacity(dimmed: false), 1, "\(text)")
            let old = figures.contains(text) ? OMDimming.lastKnown : 1
            XCTAssertEqual(text.opacity(dimmed: true), old, "\(text)")
        }
        // A ring, a bar.
        XCTAssertEqual(WidgetLook.figureOpacity(dimmed: true), OMDimming.lastKnown)
        XCTAssertEqual(WidgetLook.figureOpacity(dimmed: false), 1)
    }

    func testTheDimmingIsTheAppsOwn() {
        XCTAssertEqual(WidgetLook.figureOpacity(dimmed: true), PopoverView.readingOpacity(isLastKnown: true))
    }

    // MARK: - The small widget's ring

    /// A line's box as SwiftUI lays it out, each half rounded up so that a test errs on the tight
    /// side. The rounded design has the plain one's heights.
    private func box(_ text: WidgetText, _ weight: NSFont.Weight) -> (ascent: Double, height: Double) {
        let font = NSFont.systemFont(ofSize: text.size, weight: weight)
        let ascent = Double(font.ascender.rounded(.up))
        return (ascent, ascent + Double((-font.descender).rounded(.up)))
    }

    func testTheSmallWidgetsWindowNameStaysInsideItsRing() throws {
        let ring = OMRing.metrics(size: .widget, style: .classic)
        let inner = Double(OMRing.arcRadius(ring) - ring.lineWidth / 2)
        // The provider, the headline and the window, stacked and centred on the ring's centre.
        let window = box(.smallWindow, .medium)
        let stack = box(.smallName, .medium).height + box(.smallPercent, .bold).height + window.height
            + 2 * Double(WidgetLook.smallStackSpacing)
        let baseline = stack / 2 - window.height + window.ascent
        let chord = 2 * (inner * inner - baseline * baseline).squareRoot()
        XCTAssertLessThanOrEqual(Double(WidgetLook.smallWindowWidth), chord)

        let label = try XCTUnwrap(ClaudeOAuthProvider.knownWindow(id: "five_hour")?.label)
        let font = NSFont.systemFont(ofSize: WidgetText.smallWindow.size, weight: .medium)
        let width = (label as NSString).size(withAttributes: [.font: font]).width
        XCTAssertLessThanOrEqual(width, WidgetLook.smallWindowWidth, label)
    }

    func testTheLineUnderTheSmallRingClearsItsStrokeAndFitsTheTile() {
        let ring = OMRing.metrics(size: .widget, style: .classic)
        // The stroke is centred on the arc, so half of it is drawn outside the ring's frame.
        XCTAssertEqual(WidgetLook.smallRingOverhang, OMRing.arcRadius(ring) + ring.lineWidth / 2 - ring.diameter / 2)
        XCTAssertGreaterThanOrEqual(WidgetLook.smallNoteGap, 2)
        let stack = Double(ring.diameter + 2 * WidgetLook.smallRingOverhang + WidgetLook.smallNoteGap)
            + box(.note, .regular).height
        // The previews' tile, less the tightest margin Apple's guidelines name for a widget.
        XCTAssertLessThanOrEqual(stack, 158 - 2 * 11)
    }
}
