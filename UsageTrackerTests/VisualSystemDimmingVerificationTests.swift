import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, S4, with the plan's R4 (as amended, A3) and R5: "For a retained
/// provider the ring, the bars and the figures are dimmed by the one shared constant; words keep
/// the secondary colour; no row is dimmed twice."
///
/// The rules say which strength a view hands down; these draw the views themselves (offscreen, no
/// window) and read the pixels, so a gauge that stops reading `omFigureStrength`, or words that
/// start to, are seen.
@MainActor
final class VisualSystemDimmingVerificationTests: XCTestCase {
    /// A drawn view's opacity, pixel by pixel, on a transparent ground.
    private struct Drawing {
        let width: Int
        let height: Int
        let alpha: [Double]

        /// The strongest pixel in the columns `x` and the rows `y`, both in points at 2×.
        func strongest(x: Range<Int>? = nil, y: Range<Int>? = nil) -> Double {
            var found = 0.0
            for row in (y ?? 0..<height / 2) where row * 2 + 1 < height {
                for column in (x ?? 0..<width / 2) where column * 2 + 1 < width {
                    for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                        found = max(found, alpha[(row * 2 + dy) * width + column * 2 + dx])
                    }
                }
            }
            return found
        }

        /// The runs of rows (in points) that hold something stronger than a surface's fill.
        var bands: [Range<Int>] {
            var runs: [Range<Int>] = []
            var start: Int?
            for row in 0..<height / 2 {
                let inked = strongest(y: row..<row + 1) > 0.2
                if inked, start == nil { start = row }
                if !inked, let from = start { runs.append(from..<row); start = nil }
            }
            if let from = start { runs.append(from..<height / 2) }
            return runs
        }
    }

    private func draw<V: View>(_ view: V, width: CGFloat, height: CGFloat) throws -> Drawing {
        let renderer = ImageRenderer(
            content: view.frame(width: width, height: height, alignment: .topLeading)
                .environment(\.colorScheme, .dark)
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
        return Drawing(
            width: image.width, height: image.height,
            alpha: stride(from: 3, to: bytes.count, by: 4).map { Double(bytes[$0]) / 255 }
        )
    }

    /// At full strength the text ink and the tones are opaque; at `OMDimming.lastKnown` nothing
    /// that gave way is stronger than 0.65 (a hair more where it lies over a track).
    private func assertFull(_ value: Double, _ message: String, line: UInt = #line) {
        XCTAssertGreaterThan(value, 0.95, message, line: line)
    }

    private func assertDimmed(_ value: Double, _ message: String, line: UInt = #line) {
        XCTAssertGreaterThan(value, 0.55, message, line: line)
        XCTAssertLessThan(value, 0.75, message, line: line)
    }

    // MARK: - The gauges and the figure text

    func testTheSlimRingDrawsItsArcAndItsFigureAtTheStrengthHandedDown() throws {
        let ring = OMRing(used: 40, mode: .used, size: .medium, style: .slim)
        let live = try draw(ring, width: 54, height: 54)
        let old = try draw(ring.omFigureStrength(OMDimming.lastKnown), width: 54, height: 54)
        // The arc is out at the edge (top right of a 40 % ring), the figure in the middle.
        assertFull(live.strongest(y: 0..<10), "the arc, live")
        assertFull(live.strongest(x: 15..<39, y: 18..<36), "the figure, live")
        assertDimmed(old.strongest(y: 0..<10), "the arc, last known")
        assertDimmed(old.strongest(x: 15..<39, y: 18..<36), "the figure, last known")
    }

    func testTheClassicRingAndItsNumberGiveWayToo() throws {
        let ring = OMRing(used: 40, mode: .used, size: .medium)
        let live = try draw(ring, width: 54, height: 54)
        let old = try draw(ring.omFigureStrength(OMDimming.lastKnown), width: 54, height: 54)
        assertFull(live.strongest(y: 0..<10), "the arc, live")
        // The classic ring lies over its own track, so the two together are a little over 0.65.
        XCTAssertLessThan(old.strongest(y: 0..<10), 0.8, "the arc, last known")
        XCTAssertLessThan(
            old.strongest(x: 15..<39, y: 18..<36), live.strongest(x: 15..<39, y: 18..<36) - 0.2,
            "the number, last known"
        )
    }

    func testABarGivesWayAtTheStrengthHandedDown() throws {
        let bar = BarSegment(used: 60, mode: .used, height: 6, style: .slim)
        assertFull(try draw(bar, width: 100, height: 6).strongest(), "live")
        assertDimmed(try draw(bar.omFigureStrength(OMDimming.lastKnown), width: 100, height: 6).strongest(), "last known")
    }

    func testAnInnerStrengthReplacesAnOuterOneOnWhatIsDrawn() throws {
        let figure = OMFigureText(text: "41%", size: 20, unitSize: 12)
        let liveInsideOld = try draw(
            figure.omFigureStrength(1).omFigureStrength(OMDimming.lastKnown), width: 60, height: 26
        )
        assertFull(liveInsideOld.strongest(), "the row's own strength wins over the card's")
        let oldInsideOld = try draw(
            figure.omFigureStrength(OMDimming.lastKnown).omFigureStrength(OMDimming.lastKnown), width: 60, height: 26
        )
        assertDimmed(oldInsideOld.strongest(), "once, not 0.65 of 0.65")
    }

    func testAPagesRowDimsItsFigureAndItsBarAndLeavesItsName() throws {
        let row = OMKeyValueRow(label: "All models", value: "41%", barUsedPercent: 41, valueStyle: .figure)
        let live = try draw(row, width: 300, height: 40)
        let old = try draw(row.omFigureStrength(OMDimming.lastKnown), width: 300, height: 40)
        let top = try XCTUnwrap(old.bands.first), bar = try XCTUnwrap(old.bands.last)
        XCTAssertEqual(old.bands.count, 2, "the line and the bar")
        assertFull(old.strongest(x: 0..<120, y: top), "the window's name is words")
        assertFull(live.strongest(x: 240..<300, y: top), "the figure, live")
        assertDimmed(old.strongest(x: 240..<300, y: top), "the figure, last known")
        assertDimmed(old.strongest(y: bar), "the bar, last known")
    }

    // MARK: - The provider's tile (R4's first row, A3)

    private func tile(_ service: ServiceSnapshot) throws -> (drawing: Drawing, header: Range<Int>, middle: Range<Int>, footer: Range<Int>) {
        let view = OMProviderTile(service: service, mode: .used, barLabelWidth: 40) {}
        let drawing = try draw(view, width: 170, height: 170)
        let bands = drawing.bands
        let header = try XCTUnwrap(bands.first)
        let footer = try XCTUnwrap(bands.last)
        let middle = try XCTUnwrap(bands.dropFirst().dropLast().max { $0.count < $1.count }, "\(bands)")
        XCTAssertGreaterThan(middle.count, 40, "the ring's row: \(bands)")
        return (drawing, header, middle, footer)
    }

    private func windows(now: Date) -> [UsageBucket] {
        [
            Fixture.bucket(id: "five_hour", label: "Current session", percent: 40,
                           resetsAt: now.addingTimeInterval(3_600), kind: .session),
            Fixture.bucket(id: "seven_day", label: "All models", percent: 61,
                           resetsAt: now.addingTimeInterval(2 * 86_400), kind: .weekly),
        ]
    }

    /// The left edge of the tile's ring row holds the ring, the right of it the two caption lines.
    private let ringColumns = 12..<64
    private let captionColumns = 72..<170

    func testALiveTileIsAtFullStrengthThroughout() throws {
        let now = Date()
        let live = try tile(Fixture.snapshot(id: "antigravity", displayName: "Antigravity", buckets: windows(now: now), at: now))
        assertFull(live.drawing.strongest(y: live.header), "name")
        assertFull(live.drawing.strongest(x: ringColumns, y: live.middle), "ring")
        assertFull(live.drawing.strongest(x: captionColumns, y: live.middle), "countdown")
        assertFull(live.drawing.strongest(y: live.footer), "bar row")
    }

    func testAClosedProvidersTileDimsItsGaugesAndNotItsNameOrItsDate() throws {
        let now = Date()
        let closed = try tile(Fixture.snapshot(
            id: "antigravity", displayName: "Antigravity", buckets: windows(now: now), state: .notRunning,
            at: now.addingTimeInterval(-3_600)
        ))
        assertFull(closed.drawing.strongest(y: closed.header), "the name is words")
        assertDimmed(closed.drawing.strongest(x: ringColumns, y: closed.middle), "the ring and its figure")
        assertFull(closed.drawing.strongest(x: captionColumns, y: closed.middle), "the date says how old they are")
        assertDimmed(closed.drawing.strongest(y: closed.footer), "the second window's bar and figure")
    }

    /// The second window goes by its own reading: Claude Code's status line feeds the session
    /// while Claude's own fetch fails, and nobody feeds the week under it.
    /// Columns of the tile's second line that only its bar's filled part crosses.
    private let barColumns = 62..<84

    func testATilesBarRowIsDimmedByItsOwnWindowUnderALiveRing() throws {
        let now = Date()
        let fed = try tile(Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: now, session: 40, week: 61))
        assertFull(fed.drawing.strongest(x: ringColumns, y: fed.middle), "the fed session")
        assertDimmed(fed.drawing.strongest(x: barColumns, y: fed.footer), "the bar of the week nobody feeds")
        assertDimmed(fed.drawing.strongest(y: fed.footer), "and its figure")
    }

    func testATilesBarRowStaysFullWhereItsOwnWindowIsStillFed() throws {
        let now = Date()
        let fed = Fixture.snapshot(
            id: "claude", displayName: "Claude",
            buckets: [
                Fixture.bucket(id: "five_hour", label: "Current session", percent: 40,
                               resetsAt: now.addingTimeInterval(3_600), kind: .session,
                               source: .statusLine, asOf: now.addingTimeInterval(-60)),
                Fixture.bucket(id: "seven_day", label: "All models", percent: 61,
                               resetsAt: now.addingTimeInterval(2 * 86_400), kind: .weekly,
                               source: .statusLine, asOf: now.addingTimeInterval(-60)),
            ],
            state: .error, at: now.addingTimeInterval(-3 * 3_600)
        )
        XCTAssertTrue(fed.isRetained, "the provider itself is failing")
        let drawn = try tile(fed)
        assertFull(drawn.drawing.strongest(x: barColumns, y: drawn.footer), "the fed week's bar")
        assertFull(drawn.drawing.strongest(y: drawn.footer), "and its figure")
    }

    /// The card paints an opaque dark surface, so this reads the brightest pixel of a rectangle (in
    /// points, at 2×) instead of its alpha: the text ink is 0.96 at full strength and about 0.68 at
    /// `OMDimming.lastKnown` on that surface.
    func testTheOverviewCardDimsALastKnownWindowsFigureAndRingAndKeepsItsName() throws {
        let service = Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: Date(), session: 40, week: 61)
        let card = OverviewRingsCard(
            service: service, mode: .used, finalWarning: 90,
            footer: OverviewLine(text: "Burn rate: idle", token: .secondary), retainedCaption: nil
        )
        let renderer = ImageRenderer(content: card.frame(width: 560, height: 260).environment(\.colorScheme, .dark))
        renderer.scale = 2
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        func brightest(x: Range<Int>, y: Range<Int>, blue: Bool = false) throws -> Double {
            var found = 0.0
            for column in x.lowerBound * 2..<x.upperBound * 2 {
                for row in y.lowerBound * 2..<y.upperBound * 2 {
                    let color = try XCTUnwrap(bitmap.colorAt(x: column, y: row)?.usingColorSpace(.sRGB))
                    found = max(found, Double(blue ? color.blueComponent : color.redComponent))
                }
            }
            return found
        }
        let figures = 480..<535, sessionRow = 90..<115, weekRow = 148..<173
        XCTAssertGreaterThan(try brightest(x: figures, y: sessionRow), 0.9, "the fed session's figure")
        let old = try brightest(x: figures, y: weekRow)
        XCTAssertGreaterThan(old, 0.55, "the week's figure is there")
        XCTAssertLessThan(old, 0.8, "and last known")
        XCTAssertGreaterThan(try brightest(x: 315..<390, y: 145..<159), 0.9, "its name")
        // The week's ring is the inner one, in the colour its legend dot wears at full strength.
        let dot = try brightest(x: 297..<305, y: 155..<164, blue: true)
        let ring = try brightest(x: 224..<233, y: 125..<136, blue: true)
        XCTAssertLessThan(ring, dot - 0.1, "the week's ring gives way too")
    }

    func testAClosedPayAsYouGoTileDimsItsDollarsAndNotItsName() throws {
        let now = Date()
        func dollars(_ state: ServiceState) throws -> Drawing {
            var service = Fixture.snapshot(
                id: "claude", displayName: "Claude", plan: nil, weekCost: 6.41, state: state,
                at: now.addingTimeInterval(-3_600)
            )
            // A failed account keeps its dollars only as a carried-over reading.
            service.isCarriedOver = state != .ok
            XCTAssertEqual(service.spendHeadline, 6.41)
            return try draw(OMProviderTile(service: service, mode: .used, barLabelWidth: 40) {}, width: 170, height: 110)
        }
        let live = try dollars(.ok), old = try dollars(.error)
        let liveValue = try XCTUnwrap(live.bands.last), oldValue = try XCTUnwrap(old.bands.last)
        assertFull(old.strongest(y: try XCTUnwrap(old.bands.first)), "the name")
        assertFull(live.strongest(y: liveValue), "the dollars, live")
        assertDimmed(old.strongest(y: oldValue), "the dollars, last known")
    }
}
