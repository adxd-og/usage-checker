import AppKit
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O13: closing the tour's window counts as Skip. The red button left
/// the tour unseen and the window's reference behind, so it came back at every launch.
final class OnboardingWindowControllerTests: XCTestCase {
    /// A window that closes as AppKit does, without ever being on screen.
    private final class TourWindow: NSWindow {
        override func close() {
            delegate?.windowWillClose?(Notification(name: NSWindow.willCloseNotification, object: self))
        }
    }

    @MainActor private final class Tour {
        var seen = 0
        var asked = 0
        var windows: [NSWindow] = []
        var finish: (() -> Void)?

        func makeController() -> OnboardingWindowController {
            OnboardingWindowController(
                markSeen: { self.seen += 1 },
                askForNotifications: { self.asked += 1 },
                makeWindow: { onFinish in
                    self.finish = onFinish
                    let window = TourWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
                    window.isReleasedWhenClosed = false
                    self.windows.append(window)
                    return window
                }
            )
        }
    }

    @MainActor func testTheRedButtonMarksTheTourSeenAndClearsTheReference() {
        let tour = Tour()
        let controller = tour.makeController()
        let window = controller.currentWindow()
        XCTAssertTrue(window.delegate === controller)
        window.close()
        XCTAssertEqual(tour.seen, 1)
        XCTAssertEqual(tour.asked, 1, "a closed tour is over too")
        XCTAssertNil(controller.window)
    }

    @MainActor func testSkipAndStartTrackingCloseTheSameWay() {
        let tour = Tour()
        let controller = tour.makeController()
        _ = controller.currentWindow()
        tour.finish?()
        XCTAssertEqual(tour.seen, 1, "once, by the close")
        XCTAssertEqual(tour.asked, 1)
        XCTAssertNil(controller.window)
    }

    @MainActor func testAnOpenTourIsBroughtForwardAndAClosedOneIsBuiltAnew() {
        let tour = Tour()
        let controller = tour.makeController()
        let first = controller.currentWindow()
        XCTAssertTrue(controller.currentWindow() === first)
        XCTAssertEqual(tour.seen, 0, "an open tour is not a seen one")
        XCTAssertEqual(tour.asked, 0, "the tour's own card asks while it is open")
        first.close()
        XCTAssertFalse(controller.currentWindow() === first, "a replay starts at the first page")
        XCTAssertEqual(tour.windows.count, 2)
    }
}
