import AppKit
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O27: the window went back to the corner on every open and was gone
/// after a relaunch.
final class FloatingWindowRulesTests: XCTestCase {
    private let main = NSRect(x: 0, y: 0, width: 1_512, height: 944)
    private let second = NSRect(x: 1_512, y: 0, width: 1_920, height: 1_055)

    func testTheFirstTimeItIsTheMainDisplaysBottomRightCorner() {
        XCTAssertEqual(
            FloatingWindowRules.origin(saved: nil, visibleFrames: [main, second], main: main),
            NSPoint(x: 1_512 - 260 - 20, y: 20)
        )
    }

    func testItOpensWhereItWasLeftOnAnyDisplay() {
        for saved in [NSPoint(x: 40, y: 700), NSPoint(x: 3_000, y: 900)] {
            XCTAssertEqual(FloatingWindowRules.origin(saved: saved, visibleFrames: [main, second], main: main), saved)
        }
    }

    /// Half over an edge is where the user put it; on a display that is gone, nobody could reach it.
    func testAPlaceNoDisplayShowsGoesBackToTheCorner() {
        let overTheEdge = NSPoint(x: -100, y: 300)
        XCTAssertEqual(FloatingWindowRules.origin(saved: overTheEdge, visibleFrames: [main], main: main), overTheEdge)
        XCTAssertEqual(
            FloatingWindowRules.origin(saved: NSPoint(x: 3_000, y: 900), visibleFrames: [main], main: main),
            NSPoint(x: 1_232, y: 20)
        )
        XCTAssertNil(FloatingWindowRules.origin(saved: nil, visibleFrames: [], main: nil), "no display: AppKit centres it")
    }

    func testWhetherItWasOpenIsRemembered() throws {
        let name = "FloatingWindowRulesTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(FloatingWindowRules.wasOpen(in: defaults))
        FloatingWindowRules.remember(isOpen: true, in: defaults)
        XCTAssertTrue(FloatingWindowRules.wasOpen(in: defaults))
        FloatingWindowRules.remember(isOpen: false, in: defaults)
        XCTAssertFalse(FloatingWindowRules.wasOpen(in: defaults))
    }
}
