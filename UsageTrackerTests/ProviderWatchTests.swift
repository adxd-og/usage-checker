import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2, O12: a provider that was read and is still out after six minutes
/// is announced once; quiet hours respected, never for "Not running" or `unavailable`.
final class ProviderWatchTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_034_700)

    private func moment(_ poll: Int, every step: TimeInterval = 60) -> Date {
        start.addingTimeInterval(TimeInterval(poll) * step)
    }

    private func service(_ state: ServiceState, id: String = "claude", lastKnown: Bool = false) -> ServiceSnapshot {
        let window = Fixture.bucket(id: "five_hour", label: "Current session", percent: 40, kind: .session)
        return Fixture.snapshot(id: id, buckets: lastKnown ? [window] : [], state: state, at: start)
    }

    private func out(_ polls: Int, _ state: ServiceState = .error) -> [ServiceState] {
        Array(repeating: state, count: polls)
    }

    /// Plays one provider's polls, a minute apart unless said otherwise, and returns the numbers
    /// of the polls that sent a notification. The first poll is number 0.
    private func announced(
        _ states: [ServiceState], every step: TimeInterval = 60, lastKnown: Bool = false,
        offline: Set<Int> = [], quiet: Set<Int> = []
    ) -> [Int] {
        var watch = ProviderWatch()
        return states.indices.filter { poll in
            watch.take(
                [service(states[poll], lastKnown: lastKnown)], now: moment(poll, every: step),
                isOnline: !offline.contains(poll), speaks: !quiet.contains(poll)
            ).banner != nil
        }
    }

    func testAProviderStillOutAfterSixMinutesIsAnnouncedOnce() {
        XCTAssertEqual(announced([.ok] + out(30)), [7])
        XCTAssertEqual(announced([.ok] + out(30, .notSignedIn)), [7])
        XCTAssertEqual(announced([.ok, .error, .notSignedIn] + out(10)), [7], "out is out, whichever way")
        XCTAssertEqual(announced([.ok] + out(30), every: 30), [13])
        XCTAssertEqual(announced([.ok] + out(10), every: 1_800), [3], "never before the third failing poll")
    }

    /// Claude's own next try at a failed renewal is five minutes after the first.
    func testAProviderMendedByTheAppsOwnRetryIsNotAnnounced() {
        XCTAssertGreaterThan(ProviderWatch.settle, ClaudeRenewalGate.cooldown)
        XCTAssertEqual(announced([.ok] + out(6, .notSignedIn) + [.ok, .ok]), [])
    }

    func testAProviderThatComesBackInTimeSaysNothing() {
        XCTAssertEqual(announced([.ok] + out(5) + [.ok] + out(5) + [.ok]), [])
    }

    func testANewEpisodeIsAnnouncedAgain() {
        XCTAssertEqual(announced([.ok] + out(8) + [.ok] + out(8)), [7, 16])
    }

    func testNotRunningAndUnavailableAreNeverAnnouncedAndEndNoEpisode() {
        XCTAssertEqual(announced([.ok] + out(20, .notRunning)), [])
        XCTAssertEqual(announced([.ok] + out(20, .unavailable)), [])
        XCTAssertEqual(announced([.ok] + out(4) + [.notRunning] + out(8)), [12], "the count starts over")
        XCTAssertEqual(announced([.ok] + out(8) + [.notRunning] + out(20)), [7], "one episode")
    }

    /// There was no watching to stop: the page says that the provider needs a sign-in.
    func testAProviderThatNeverAnsweredIsNotAnnounced() {
        XCTAssertEqual(announced(out(30, .notSignedIn)), [])
    }

    /// Its last-known numbers are on screen from an earlier run, and nobody has said they stopped.
    func testAProviderAlreadyOutWhenTheAppStartsIsAnnouncedOnce() {
        XCTAssertEqual(announced(out(30, .notSignedIn), lastKnown: true), [6])
    }

    func testRefreshesByHandWaitForTheClock() {
        XCTAssertEqual(announced([.ok] + out(20), every: 5), [])
    }

    func testAPollWithoutANetworkCountsForNothing() {
        XCTAssertEqual(announced([.ok] + out(30), offline: Set(1...30)), [])
        XCTAssertEqual(announced([.ok] + out(30), offline: Set(2...20)), [26], "its minutes do not count either")
        XCTAssertEqual(announced([.ok] + out(8) + [.ok] + out(20), offline: [9]), [7], "nor is it a recovery")
    }

    func testASleepOrALockStartsTheCountAgain() {
        var watch = ProviderWatch()
        func sends(_ poll: Int, _ state: ServiceState = .error) -> Bool {
            watch.take([service(state)], now: moment(poll), isOnline: true, speaks: true).banner != nil
        }
        XCTAssertFalse(sends(0, .ok))
        for poll in 1...6 { XCTAssertFalse(sends(poll), "poll \(poll)") }
        watch.restart()
        for poll in 7...12 { XCTAssertFalse(sends(poll), "poll \(poll)") }
        XCTAssertTrue(sends(13))
        watch.restart()
        for poll in 14...30 { XCTAssertFalse(sends(poll), "announced stays announced: poll \(poll)") }
    }

    /// Claude goes out at poll 1, Codex at poll 6.
    private func bothAnnounced() -> (watch: ProviderWatch, banner: ProviderProblemCopy.Banner?) {
        var watch = ProviderWatch()
        var banner: ProviderProblemCopy.Banner?
        for poll in 0...7 {
            let step = watch.take(
                [service(poll < 1 ? .ok : .error, id: "claude"), service(poll < 6 ? .ok : .notSignedIn, id: "codex")],
                now: moment(poll), isOnline: true, speaks: true
            )
            XCTAssertEqual(step.banner != nil, poll == 7, "poll \(poll)")
            banner = step.banner ?? banner
        }
        return (watch, banner)
    }

    func testProvidersThatAreOutTogetherShareOneNotificationWhateverTheirCounts() {
        let sent = bothAnnounced()
        XCTAssertEqual(sent.banner?.title, "Claude and Codex can't be read")
        var watch = sent.watch
        for poll in 8...30 {
            let step = watch.take(
                [service(.error, id: "claude"), service(.notSignedIn, id: "codex")], now: moment(poll), isOnline: true, speaks: true
            )
            XCTAssertEqual(step, ProviderWatch.Step(), "poll \(poll)")
        }
    }

    func testTheNotificationIsWithdrawnWhenEveryProviderItNamedIsBack() throws {
        let sent = bothAnnounced()
        let banner = try XCTUnwrap(sent.banner)
        var watch = sent.watch
        func withdrawn(_ poll: Int, codex: ServiceState) -> [String] {
            watch.take(
                [service(.ok, id: "claude"), service(codex, id: "codex")], now: moment(poll), isOnline: true, speaks: true
            ).withdrawn
        }
        XCTAssertEqual(withdrawn(8, codex: .notSignedIn), [], "Codex is still out")
        XCTAssertEqual(withdrawn(9, codex: .ok), [banner.identifier])
        XCTAssertEqual(withdrawn(10, codex: .ok), [])
    }

    /// Quiet hours hold it; the first poll after them sends it, if it is still true.
    func testQuietHoursHoldItUntilTheyEnd() {
        XCTAssertEqual(announced([.ok] + out(12), quiet: [7, 8, 9]), [10])
        XCTAssertEqual(announced([.ok] + out(8) + [.ok, .ok], quiet: [7, 8, 9]), [])
    }

    func testAnAnnouncedProviderStaysAnnouncedAcrossARelaunch() throws {
        let sent = bothAnnounced()
        let banner = try XCTUnwrap(sent.banner)
        var watch = ProviderWatch(announced: sent.watch.announced)
        func poll(_ index: Int, _ state: ServiceState) -> ProviderWatch.Step {
            watch.take([service(state, lastKnown: true)], now: moment(index), isOnline: true, speaks: true)
        }
        for index in 100...130 { XCTAssertEqual(poll(index, .notSignedIn), ProviderWatch.Step(), "poll \(index)") }
        XCTAssertEqual(poll(131, .ok).withdrawn, [banner.identifier], "Codex is not shown, so it holds nothing")
        XCTAssertNil(watch.announced["claude"], "its good reading clears the mark")
        for index in 132...137 { XCTAssertNil(poll(index, .notSignedIn).banner, "poll \(index)") }
        XCTAssertNotNil(poll(138, .notSignedIn).banner, "a new episode")
    }

    func testAProviderSwitchedOffIsNotCountedAndKeepsItsMark() {
        var watch = ProviderWatch()
        func sends(_ poll: Int, _ services: [ServiceSnapshot]) -> Bool {
            watch.take(services, now: moment(poll), isOnline: true, speaks: true).banner != nil
        }
        XCTAssertFalse(sends(0, [service(.ok)]))
        for poll in 1...5 { XCTAssertFalse(sends(poll, [service(.error)])) }
        XCTAssertFalse(sends(6, []))
        for poll in 7...20 { XCTAssertFalse(sends(poll, [service(.error)]), "switched on again, it has not answered: \(poll)") }

        var marked = ProviderWatch(announced: ["claude": "provider-problem:1:claude"])
        _ = marked.take([], now: moment(0), isOnline: true, speaks: true)
        for poll in 1...20 {
            let step = marked.take([service(.error, lastKnown: true)], now: moment(poll), isOnline: true, speaks: true)
            XCTAssertNil(step.banner, "poll \(poll)")
        }
    }
}
