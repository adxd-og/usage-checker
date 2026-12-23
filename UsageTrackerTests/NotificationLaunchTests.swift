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

/// § U3, O3: "The one-time hooks banner is sent only once authorization exists". It is marked as
/// sent the moment it is scheduled, so one scheduled while macOS dropped it was lost for good.
final class NotificationLaunchOrderTests: XCTestCase {
    /// macOS's side: what it answers now, and what it answers after a request.
    @MainActor private final class Centre {
        var steps: [String] = []
        private var access: NotificationAccess
        private let answer: NotificationAccess

        init(_ access: NotificationAccess, answering answer: NotificationAccess = .allowed) {
            self.access = access
            self.answer = answer
        }

        var client: NotificationAccessClient {
            NotificationAccessClient(
                read: { await MainActor.run { self.steps.append("read"); return self.access } },
                request: { await MainActor.run { self.steps.append("request"); self.access = self.answer } }
            )
        }
    }

    @MainActor private func launch(_ centre: Centre, hasSeenOnboarding: Bool) async -> [String] {
        await NotificationLaunch.run(
            hasSeenOnboarding: hasSeenOnboarding, client: centre.client,
            promptForHooks: { centre.steps.append("banner") }
        )
        return centre.steps
    }

    @MainActor func testDuringTheTourNothingIsAskedAndNoBannerIsSpent() async {
        let steps = await launch(Centre(.notAsked), hasSeenOnboarding: false)
        XCTAssertEqual(steps, ["read"])
    }

    @MainActor func testTheBannerWaitsForTheAnswer() async {
        let steps = await launch(Centre(.notAsked, answering: .allowed), hasSeenOnboarding: true)
        XCTAssertEqual(steps, ["request", "read", "banner"])
    }

    @MainActor func testARefusalKeepsTheBannerForAnotherLaunch() async {
        let refused = await launch(Centre(.notAsked, answering: .denied), hasSeenOnboarding: true)
        XCTAssertEqual(refused, ["request", "read"])
        let later = await launch(Centre(.quiet, answering: .quiet), hasSeenOnboarding: true)
        XCTAssertEqual(later, ["request", "read", "banner"], "Notification Centre alone still shows it")
    }

    @MainActor func testATourReplayedOnAMacThatAllowsThemAsksForNothing() async {
        let steps = await launch(Centre(.allowed), hasSeenOnboarding: false)
        XCTAssertEqual(steps, ["read", "banner"])
    }

    /// Skip, Start tracking and the red button alike: an alert sent while macOS was never asked is
    /// dropped by macOS and marked as sent by Brioche, for as long as Brioche runs.
    @MainActor func testATourThatEndsWithNotificationsNeverAskedForAsksThen() async {
        let centre = Centre(.notAsked)
        await NotificationLaunch.tourEnded(client: centre.client)
        XCTAssertEqual(centre.steps, ["read", "request"])
    }

    @MainActor func testATourThatEndsWithAnAnswerAlreadyGivenAsksNothing() async {
        XCTAssertTrue(NotificationLaunch.asksAtTourEnd(.notAsked))
        for access: NotificationAccess in [.denied, .quiet, .allowed] {
            XCTAssertFalse(NotificationLaunch.asksAtTourEnd(access), "\(access)")
            let centre = Centre(access)
            await NotificationLaunch.tourEnded(client: centre.client)
            XCTAssertEqual(centre.steps, ["read"], "\(access)")
        }
    }
}
