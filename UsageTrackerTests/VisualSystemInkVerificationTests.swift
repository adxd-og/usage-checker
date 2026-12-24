import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, S3: "`warningText` and `criticalText` tokens beside `okText` …
/// every place a tone paints words uses them."
///
/// A caption names its tone; the view is what paints it in the ink. These draw the two views every
/// Settings caption and failed action go through (offscreen, no window) on a light appearance and
/// read the colour that arrives.
@MainActor
final class VisualSystemInkVerificationTests: XCTestCase {
    /// The colour of the most opaque pixel a view drew, in sRGB, on a light appearance.
    private func ink<V: View>(of view: V) throws -> (red: Double, green: Double, blue: Double) {
        let renderer = ImageRenderer(
            content: view.frame(width: 200, height: 20, alignment: .topLeading)
                .environment(\.colorScheme, .light)
        )
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let solid = stride(from: 0, to: bytes.count, by: 4).max { bytes[$0 + 3] < bytes[$1 + 3] }
        let at = try XCTUnwrap(solid)
        XCTAssertGreaterThan(Double(bytes[at + 3]) / 255, 0.95, "a solid pixel to read")
        return (Double(bytes[at]) / 255, Double(bytes[at + 1]) / 255, Double(bytes[at + 2]) / 255)
    }

    private func assertDrawn<V: View>(_ view: V, in token: OMColorToken, line: UInt = #line) throws {
        let drawn = try ink(of: view)
        let wanted = OMPalette.rgba(token, scheme: .light)
        XCTAssertEqual(drawn.red, wanted.red, accuracy: 0.03, "red", line: line)
        XCTAssertEqual(drawn.green, wanted.green, accuracy: 0.03, "green", line: line)
        XCTAssertEqual(drawn.blue, wanted.blue, accuracy: 0.03, "blue", line: line)
    }

    /// Full blocks, so that there are pixels the ink covers whole.
    private let words = "████████"

    func testASettingsCaptionThatNamesATonePaintsItsWordsInTheInk() throws {
        try assertDrawn(SettingsCaptionText(caption: SettingsCaption(text: words, token: .warning)), in: .warningText)
        try assertDrawn(SettingsCaptionText(caption: SettingsCaption(text: words, token: .critical)), in: .criticalText)
        try assertDrawn(SettingsCaptionText(caption: SettingsCaption(text: words, token: .ok)), in: .okText)
    }

    func testAFailedActionsMessageIsPaintedInTheRedInk() throws {
        try assertDrawn(SettingsErrorText(message: words), in: .criticalText)
    }
}
