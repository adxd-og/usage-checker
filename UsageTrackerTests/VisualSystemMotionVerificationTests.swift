import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U6, S23: under Reduce Motion a change is there at once. A view that
/// has no value to hang a modifier on writes through `OMMotion.write`; this reads the animation the
/// redraw it causes is made under, in a view hosted offscreen (no window).
@MainActor
final class VisualSystemMotionVerificationTests: XCTestCase {
    @Observable final class Model { var count = 0 }

    final class Seen { var animations: [Animation?] = [] }

    struct Probe: View {
        let model: Model
        let seen: Seen

        var body: some View {
            Text("\(model.count)")
                .transaction { seen.animations.append($0.animation) }
        }
    }

    private func animation(ofAWriteWithReduceMotion reduceMotion: Bool) throws -> Animation? {
        let model = Model()
        let seen = Seen()
        let host = NSHostingView(rootView: Probe(model: model, seen: seen))
        host.frame = NSRect(x: 0, y: 0, width: 100, height: 20)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        seen.animations = []
        OMMotion.write(.smooth(duration: 0.2), reduceMotion: reduceMotion) { model.count = 1 }
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertFalse(seen.animations.isEmpty, "the view was redrawn")
        return try XCTUnwrap(seen.animations.first)
    }

    func testAWriteCarriesItsAnimationOnlyWhileReduceMotionIsOff() throws {
        XCTAssertEqual(try animation(ofAWriteWithReduceMotion: false), .smooth(duration: 0.2))
        XCTAssertNil(try animation(ofAWriteWithReduceMotion: true))
    }
}
