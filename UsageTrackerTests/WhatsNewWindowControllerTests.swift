import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F9: "the mark is written when the window is shown" and "The window
/// is dropped when it closes" (on macOS 27 text made in a closed, hidden window drew upside down).
/// The window is a plain object here: no test opens one.
final class WhatsNewWindowControllerTests: XCTestCase {
    private final class FakeWindow: WhatsNewWindowing {
        private let onForward: @MainActor () -> Void

        init(onForward: @escaping @MainActor () -> Void) {
            self.onForward = onForward
        }

        func bringForward() { onForward() }
    }

    /// A window that was made: what it was given, and the object itself, which only the controller
    /// may keep alive.
    @MainActor private final class Made {
        let releases: [String]
        let openedBy: WhatsNewOpener
        let close: @MainActor () -> Void
        weak var window: FakeWindow?

        init(
            releases: [String], openedBy: WhatsNewOpener, close: @escaping @MainActor () -> Void, window: FakeWindow
        ) {
            self.releases = releases
            self.openedBy = openedBy
            self.close = close
            self.window = window
        }
    }

    @MainActor private final class Mac {
        var stored: String?
        var running: String? = "4.5.0"
        var releases = [
            WhatsNewRelease(version: ReleaseVersion(4, 5), cards: [WhatsNewCard(title: "New", text: "A sentence.")]),
            WhatsNewRelease(version: ReleaseVersion(4, 4), cards: [WhatsNewCard(title: "Older", text: "A sentence.")]),
        ]
        var made: [Made] = []
        var broughtForward = 0

        func makeController() -> WhatsNewWindowController {
            WhatsNewWindowController(ports: WhatsNewWindowController.Ports(
                storedVersion: { self.stored },
                store: { self.stored = $0 },
                runningVersion: { self.running },
                releases: { self.releases },
                makeWindow: { releases, openedBy, onClose in
                    let window = FakeWindow(onForward: { self.broughtForward += 1 })
                    self.made.append(Made(
                        releases: releases.map(\.version.text), openedBy: openedBy, close: onClose, window: window
                    ))
                    return window
                }
            ))
        }
    }

    /// One that opened by itself can come up under a key meant for the app in front.
    func testNoKeyClosesTheWindowThatOpenedByItself() {
        XCTAssertEqual(WhatsNewOpener.launch.closingKeys, [])
        XCTAssertEqual(WhatsNewOpener.settings.closingKeys, [.defaultAction, .cancelAction])
    }

    /// With Keyboard navigation on, a Space meant for the app in front would press the control.
    func testNoControlHasTheKeyboardInTheWindowThatOpenedByItself() {
        XCTAssertFalse(WhatsNewOpener.launch.givesAControlTheKeyboard)
        XCTAssertTrue(WhatsNewOpener.settings.givesAControlTheKeyboard)
    }

    @MainActor func testTheFirstLaunchAfterAnUpdateShowsTheCardsOnceAndMarksThemThen() async {
        let mac = Mac()
        let controller = mac.makeController()
        await controller.appLaunched(hasSeenOnboarding: true, islandOpened: false) {
            XCTAssertEqual(mac.made.count, 0, "a beat in, as the tour does")
            XCTAssertNil(mac.stored, "marked when it is shown, not when it is decided")
        }
        XCTAssertEqual(mac.made.map(\.releases), [["4.5", "4.4"]])
        XCTAssertEqual(mac.made.map(\.openedBy), [.launch])
        XCTAssertEqual(mac.broughtForward, 1)
        XCTAssertEqual(mac.stored, "4.5.0")

        await mac.makeController().appLaunched(hasSeenOnboarding: true, islandOpened: false) {
            XCTFail("nothing to wait for")
        }
        XCTAssertEqual(mac.made.count, 1, "the next launch has nothing to say")
    }

    @MainActor func testAFreshInstallIsMarkedAndShownNothing() async {
        let mac = Mac()
        await mac.makeController().appLaunched(hasSeenOnboarding: false, islandOpened: false) {}
        XCTAssertEqual(mac.made.count, 0)
        XCTAssertEqual(mac.stored, "4.5.0")
    }

    @MainActor func testALaunchThatOpenedTheIslandLeavesTheCardsToTheNextOne() async {
        let mac = Mac()
        await mac.makeController().appLaunched(hasSeenOnboarding: true, islandOpened: true) {}
        XCTAssertEqual(mac.made.count, 0)
        XCTAssertNil(mac.stored)
        await mac.makeController().appLaunched(hasSeenOnboarding: true, islandOpened: false) {}
        XCTAssertEqual(mac.made.map(\.releases), [["4.5", "4.4"]])
        XCTAssertEqual(mac.stored, "4.5.0")
    }

    /// Reset all settings, an update, then the tour: the tour has the launch it opens in.
    @MainActor func testTheLaunchTheTourOpensInLeavesTheCardsToTheNextOne() async {
        let mac = Mac()
        mac.stored = "4.4.0"
        await mac.makeController().appLaunched(hasSeenOnboarding: false, islandOpened: false) {}
        XCTAssertEqual(mac.made.count, 0)
        XCTAssertEqual(mac.stored, "4.4.0")
        await mac.makeController().appLaunched(hasSeenOnboarding: true, islandOpened: false) {}
        XCTAssertEqual(mac.made.map(\.releases), [["4.5"]])
    }

    @MainActor func testAClosedWindowIsDroppedAndTheNextOneIsBuiltAnew() {
        let mac = Mac()
        let controller = mac.makeController()
        controller.showNewest()
        XCTAssertNotNil(mac.made[0].window)
        mac.made[0].close()
        XCTAssertNil(controller.window)
        XCTAssertNil(mac.made[0].window, "nothing keeps a closed window")
        controller.showNewest()
        XCTAssertEqual(mac.made.count, 2)
        XCTAssertNotNil(mac.made[1].window)
    }

    /// One window, with the cards it was opened with and the keys of whoever opened it.
    @MainActor func testAnOpenWindowIsBroughtForward() async {
        let mac = Mac()
        let controller = mac.makeController()
        await controller.appLaunched(hasSeenOnboarding: true, islandOpened: false) {}
        controller.showNewest()
        XCTAssertEqual(mac.made.map(\.openedBy), [.launch])
        XCTAssertEqual(mac.broughtForward, 2)
    }

    /// After a launch that showed 4.5's alone, and on a fix release with no cards.
    @MainActor func testTheRowInSettingsShowsTheNewestCardsOfTheTableAndMarksThemToo() {
        let mac = Mac()
        mac.running = "4.5.1"
        mac.stored = "4.4.0"
        mac.releases.insert(WhatsNewRelease(version: ReleaseVersion(4, 5, 1), cards: []), at: 0)
        mac.makeController().showNewest()
        XCTAssertEqual(mac.made.map(\.releases), [["4.5", "4.4"]])
        XCTAssertEqual(mac.made.map(\.openedBy), [.settings])
        XCTAssertEqual(mac.stored, "4.5.1")
    }

    @MainActor func testOnAnOlderCopyTheRowLeavesTheNewerMark() {
        let mac = Mac()
        mac.stored = "4.6.0"
        mac.makeController().showNewest()
        XCTAssertEqual(mac.made.count, 1)
        XCTAssertEqual(mac.stored, "4.6.0")
    }

    @MainActor func testWithNoCardsAnywhereTheRowOpensNothing() {
        let mac = Mac()
        mac.releases = [WhatsNewRelease(version: ReleaseVersion(4, 5), cards: [])]
        mac.makeController().showNewest()
        XCTAssertEqual(mac.made.count, 0)
        XCTAssertNil(mac.stored)
    }
}
