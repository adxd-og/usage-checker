import AppKit
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, O18 and S21: "Each ear's tooltip is its VoiceOver label; the dot is
/// tinted by reason (accent for an agent, warning for a limit, critical for a sign-in)."
///
/// The rules choose the colour and the words; these are what carries them to the screen: the pill
/// that hands an ear to its view, and the view that draws the dot. A panel is built, never ordered in.
@MainActor
final class VisualSystemEarDotVerificationTests: XCTestCase {
    private func ears(dot: OMColorToken, left: String, right: String) -> IslandEars {
        IslandEars(
            left: IslandEars.Ear(mark: .neutralDot, action: .open(subject: nil, reveal: .agents), label: left, dotToken: dot),
            right: IslandEars.Ear(mark: .number(lines: ["92%"]), action: .open(subject: "claude", reveal: nil), label: right)
        )
    }

    func testAPillHandsEachEarItsWordsAndItsDotsColour() {
        let pill = RestingPill(displayID: 1)
        for dot in [OMColorToken.accent, .warning, .critical] {
            pill.show(ears(dot: dot, left: "movie needs you, go to it", right: "Claude week 92 percent used, open Claude"))
            XCTAssertEqual(pill.leftEarView.content, .dot(dot))
            XCTAssertEqual(pill.leftEarView.toolTip, "movie needs you, go to it")
            XCTAssertEqual(pill.rightEarView.toolTip, "Claude week 92 percent used, open Claude")
        }
        pill.show(.none)
        XCTAssertNil(pill.leftEarView.toolTip, "no ear, no words left behind")
        XCTAssertNil(pill.rightEarView.toolTip)
    }

    /// The colour in the middle of an ear that shows a dot, as it is drawn.
    private func drawnDot(_ token: OMColorToken) throws -> NSColor {
        let ear = RestingEarView(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        ear.content = .dot(token)
        let bitmap = try XCTUnwrap(ear.bitmapImageRepForCachingDisplay(in: ear.bounds))
        ear.cacheDisplay(in: ear.bounds, to: bitmap)
        let middle = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2))
        return try XCTUnwrap(middle.usingColorSpace(.sRGB))
    }

    func testTheDotIsDrawnInTheColourItWasGiven() throws {
        for token in [OMColorToken.accent, .warning, .critical] {
            let drawn = try drawnDot(token)
            let wanted = OMPalette.rgba(token, scheme: .dark)
            XCTAssertEqual(drawn.redComponent, wanted.red, accuracy: 0.04, "\(token)")
            XCTAssertEqual(drawn.greenComponent, wanted.green, accuracy: 0.04, "\(token)")
            XCTAssertEqual(drawn.blueComponent, wanted.blue, accuracy: 0.04, "\(token)")
            XCTAssertEqual(drawn.alphaComponent, 1, accuracy: 0.02, "\(token)")
        }
    }
}
