import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O3: the tour asks for notifications, not the launch. A first
/// launch raised macOS's dialog over the tour's first page, before a word about what it is for.
final class NotificationLaunchTests: XCTestCase {
    func testWhileTheTourIsNotFinishedLaunchAsksForNothing() {
        XCTAssertFalse(NotificationLaunch.asksAtLaunch(hasSeenOnboarding: false))
    }

    /// Someone who skipped the tour, or updated from a version that had already shown it.
    func testOnceTheTourIsOverLaunchAsks() {
        XCTAssertTrue(NotificationLaunch.asksAtLaunch(hasSeenOnboarding: true))
    }
}
