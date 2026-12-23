import AppKit
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2, S15: the menu bar item's tooltip is built when the pointer enters,
/// so its "Updated …" counts to that moment and not to the last poll.
@MainActor
final class PointerEntryTests: XCTestCase {
    private func event(_ type: NSEvent.EventType) throws -> NSEvent {
        try XCTUnwrap(NSEvent.enterExitEvent(
            with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil
        ))
    }

    func testEachTimeThePointerComesInItCallsBackAndNotWhenItLeaves() throws {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 18))
        var entries = 0
        let entry = PointerEntry(view: view) { entries += 1 }
        entry.mouseEntered(with: try event(.mouseEntered))
        entry.mouseExited(with: try event(.mouseExited))
        entry.mouseEntered(with: try event(.mouseEntered))
        XCTAssertEqual(entries, 2)
    }

    /// The item belongs to an app that is never in front, and it grows and shrinks with its pills.
    func testItWatchesTheWholeViewWhateverAppIsInFront() throws {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 18))
        let entry = PointerEntry(view: view) {}
        let area = try XCTUnwrap(view.trackingAreas.first)
        XCTAssertTrue(area.owner === entry)
        XCTAssertTrue(area.options.isSuperset(of: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]))
    }
}
