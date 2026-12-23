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

    private func makeScheduler(onFire: @escaping @Sendable () -> Void) -> WallClockScheduler {
        let scheduler = WallClockScheduler(label: "WallClockSchedulerTests")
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
}
