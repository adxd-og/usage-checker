import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure, § P2, K2: "A lid that could not be read is not an open lid":
/// the last good reading stands, and a lid never read since the helper started counts as open.
final class KeepAwakeUnreadLidTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)
    private let closedLid = KeepAwakeLid(closed: true, causesSleep: true)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeepAwakeUnreadLidTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Started and armed at t0; the calls so far are forgotten.
    private func armed(_ fake: FakeKeepAwakeMachine, seconds: TimeInterval = 7_200) async -> KeepAwakeService {
        let service = KeepAwakeService(
            machine: fake.machine(),
            stateFile: KeepAwakeStateFile(url: directory.appendingPathComponent("keepawake.json"))
        )
        _ = await service.start(now: t0)
        _ = await service.arm(seconds: seconds, floorEnabled: true, now: t0)
        fake.with { $0.calls = [] }
        return service
    }

    func testAFailedReadingDoesNotStopTheHeatGuard() async {
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.lid = closedLid }
        let service = await armed(fake)
        fake.with { $0.lidReadable = false; $0.thermal = .critical }
        let reply = await service.tick(now: t0 + 60)
        XCTAssertEqual(reply.state, .ended(at: t0 + 60, reason: .overheated))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read", "sleepnow"])
    }

    func testAFailedReadingAtTheDeadlineStillPutsAClosedMacToSleep() async {
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.lid = closedLid }
        let service = await armed(fake, seconds: 120)
        fake.with { $0.lidReadable = false }
        let reply = await service.tick(now: t0 + 120)
        XCTAssertEqual(reply.state, .ended(at: t0 + 120, reason: .deadline))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read", "sleepnow"])
    }

    /// The clear failed at the deadline, so the sleep is owed; the reading that comes with the
    /// retry fails, and the sleep is still paid.
    func testAFailedReadingDoesNotDropAnOwedSleep() async {
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.lid = closedLid }
        let service = await armed(fake, seconds: 120)
        fake.with { $0.failSetsRemaining = 1 }
        _ = await service.tick(now: t0 + 120)
        XCTAssertEqual(fake.with { $0.calls }, ["set 0"])
        fake.with { $0.calls = []; $0.lidReadable = false }
        _ = await service.tick(now: t0 + 180)
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read", "sleepnow"])
    }

    /// The last good reading said open, so the Mac's heat is ordinary use; the next good reading
    /// takes over.
    func testTheLastGoodReadingStandsUntilTheNextOne() async {
        let fake = FakeKeepAwakeMachine()
        let service = await armed(fake)
        fake.with { $0.lid = closedLid; $0.lidReadable = false; $0.thermal = .critical }
        let unread = await service.tick(now: t0 + 60)
        XCTAssertTrue(unread.state.isArmed)
        fake.with { $0.lidReadable = true }
        let read = await service.tick(now: t0 + 120)
        XCTAssertEqual(read.state, .ended(at: t0 + 120, reason: .overheated))
    }

    /// What is left of the accepted risk: a registry that has not answered since the helper
    /// started.
    func testALidNeverReadCountsAsOpen() async {
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.lid = closedLid; $0.lidReadable = false; $0.thermal = .critical }
        let service = await armed(fake, seconds: 120)
        let hot = await service.tick(now: t0 + 60)
        XCTAssertTrue(hot.state.isArmed, "no heat guard")
        let over = await service.tick(now: t0 + 120)
        XCTAssertEqual(over.state, .ended(at: t0 + 120, reason: .deadline))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read"], "and no sleep")
    }
}
