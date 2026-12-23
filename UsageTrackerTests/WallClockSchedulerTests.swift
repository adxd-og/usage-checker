import XCTest
@testable import Omelette

/// The helper's one-shot timer (keep-awake spec 2026-10-26, § Helper; backlog closure spec
/// 2026-12-23, § P2, A4). GCD's timers run against the Mac's own clocks, so these tests use real
/// ones, a fraction of a second ahead: what they check is which timer fires, how often, and what
/// cancels it, never how long it took.
final class WallClockSchedulerTests: XCTestCase {
    /// How often `onFire` ran.
    private final class Fires: @unchecked Sendable {
        private let lock = NSLock()
        private var times = 0
        var count: Int { lock.withLock { times } }
        func add() { lock.withLock { times += 1 } }
    }

    /// Kept for the test's length, as the daemon keeps its two for its life.
    private var scheduler: WallClockScheduler?

    override func tearDownWithError() throws {
        scheduler?.schedule(nil)
        scheduler = nil
    }

    private func makeScheduler(
        uptimeToo: Bool = false,
        now: @escaping @Sendable () -> Date = { Date() },
        onFire: @escaping @Sendable () -> Void
    ) -> WallClockScheduler {
        let scheduler = WallClockScheduler(label: "WallClockSchedulerTests", uptimeToo: uptimeToo, now: now)
        scheduler.onFire = onFire
        self.scheduler = scheduler
        return scheduler
    }

    /// Lets `seconds` go by, for a timer that must not fire in them.
    private func letPass(_ seconds: TimeInterval) {
        let nothing = expectation(description: "\(seconds) s went by")
        nothing.isInverted = true
        wait(for: [nothing], timeout: seconds)
    }

    func testItFiresOnceAtItsTime() {
        let fires = Fires()
        let fired = expectation(description: "the timer fired")
        let scheduler = makeScheduler { fires.add(); fired.fulfill() }
        scheduler.schedule(Date() + 0.05)
        wait(for: [fired], timeout: 10)
        letPass(0.3)
        XCTAssertEqual(fires.count, 1)
    }

    func testNilCancelsThePendingTimer() {
        let fires = Fires()
        let scheduler = makeScheduler { fires.add() }
        scheduler.schedule(Date() + 1)
        scheduler.schedule(nil)
        letPass(1.3)
        XCTAssertEqual(fires.count, 0)
    }

    func testANewTimeReplacesThePendingOne() {
        let fires = Fires()
        let scheduler = makeScheduler { fires.add() }
        scheduler.schedule(Date() + 1)
        scheduler.schedule(Date() + 3_600)
        letPass(1.3)
        XCTAssertEqual(fires.count, 0)
    }

    // MARK: - The tick's second timer (backlog closure spec 2026-12-23, § P2, A4)

    /// The clock went back an hour after the tick was asked for: the wall time is an hour away,
    /// the delay it stood for is not.
    func testAClockSetBackDoesNotHoldTheTick() {
        let fired = expectation(description: "the uptime timer fired")
        let wanted = Date() + 3_600
        let scheduler = makeScheduler(uptimeToo: true, now: { wanted - 0.05 }) { fired.fulfill() }
        scheduler.schedule(wanted)
        wait(for: [fired], timeout: 10)
    }

    /// Uptime stops in sleep and the wall clock may be set forward: the wall time still fires.
    func testTheWallTimeStillFiresWhenItComesFirst() {
        let fired = expectation(description: "the wall timer fired")
        let wanted = Date() + 0.05
        let scheduler = makeScheduler(uptimeToo: true, now: { wanted - 30 }) { fired.fulfill() }
        scheduler.schedule(wanted)
        wait(for: [fired], timeout: 10)
    }

    func testTheFirstToFireCancelsTheOther() {
        // How far off the wall time is, and the delay the uptime timer is given.
        for (wall, uptime) in [(0.3, 0.1), (0.1, 0.3)] {
            let fires = Fires()
            let first = expectation(description: "one of the two fired")
            first.assertForOverFulfill = false
            let wanted = Date() + wall
            let scheduler = makeScheduler(uptimeToo: true, now: { wanted - uptime }) { fires.add(); first.fulfill() }
            scheduler.schedule(wanted)
            wait(for: [first], timeout: 10)
            letPass(0.6)
            XCTAssertEqual(fires.count, 1, "wall \(wall) s, uptime \(uptime) s")
        }
    }

    func testNilCancelsBothTimers() {
        let fires = Fires()
        let wanted = Date() + 1
        let scheduler = makeScheduler(uptimeToo: true, now: { wanted - 1 }) { fires.add() }
        scheduler.schedule(wanted)
        scheduler.schedule(nil)
        letPass(1.3)
        XCTAssertEqual(fires.count, 0)
    }

    /// The idle exit's scheduler: an early fire would be lost, because `exitIfIdle` re-checks the
    /// wall time and asks for no other.
    func testWithoutTheUptimeTimerOnlyTheWallTimeFires() {
        let fires = Fires()
        let wanted = Date() + 3_600
        let scheduler = makeScheduler(now: { wanted - 0.05 }) { fires.add() }
        scheduler.schedule(wanted)
        letPass(0.5)
        XCTAssertEqual(fires.count, 0)
    }
}
