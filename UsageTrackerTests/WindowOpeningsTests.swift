import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: Claude Code's version is read again when Settings opens. The
/// window outlives its close, so an opening is told from its events.
final class WindowOpeningsTests: XCTestCase {
    func testAWindowOpensOnceUntilItIsClosed() {
        var window = WindowOpenings()
        XCTAssertTrue(window.isOpening(.becameKey))
        XCTAssertFalse(window.isOpening(.becameKey), "back from another window")
        XCTAssertFalse(window.isOpening(.closed))
        XCTAssertFalse(window.isOpening(.closed))
        XCTAssertTrue(window.isOpening(.becameKey), "shown again after a close")
        XCTAssertFalse(window.isOpening(.becameKey))
    }
}
