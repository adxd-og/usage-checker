import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure, § P2, K8: "Within one helper lifetime the mode ends at its
/// wall deadline or when the time elapsed since the arm, on a clock nobody can set, has reached
/// the armed duration, whichever comes first." In these tests `now` is the wall clock, which the
/// user may set, and the steady reading is the other one.
final class KeepAwakeSteadyClockTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)
    private let closedLid = KeepAwakeLid(closed: true, causesSleep: true)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeepAwakeSteadyClockTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func stateFile(_ name: String = "keepawake.json") -> KeepAwakeStateFile {
        KeepAwakeStateFile(url: directory.appendingPathComponent(name))
    }

    // MARK: - The engine

    /// Armed for two hours at t0, the steady clock at 1 000: the time is up when it reads 8 200.
    private func armedEngine() -> KeepAwakeEngine {
        var engine = KeepAwakeEngine()
        engine.readSteadyClock(1_000)
        _ = engine.arm(duration: 7_200, floorEnabled: true, now: t0, lidClosed: false)
        return engine
    }

    /// The clock was set back three hours: the deadline is far off, the two hours are not.
    func testAClockSetBackEndsTheModeOnceTheArmedTimeHasPassed() {
        var engine = armedEngine()
        engine.readSteadyClock(8_199)
        let almost = engine.tick(now: t0 - 3_601, lidClosed: true)
        XCTAssertEqual(almost.state, .armed(deadline: t0 + 7_200, floorEnabled: true), "a second short, the deadline as it was")
        XCTAssertEqual(engine.nextTick(now: t0 - 3_601), t0 - 3_600, "the next tick is the end of the armed time")
        engine.readSteadyClock(8_200)
        let output = engine.tick(now: t0 - 3_600, lidClosed: true)
        XCTAssertEqual(
            output,
            KeepAwakeEngine.Output(sleepDisabled: false, sleepNow: true, state: .ended(at: t0 + 7_200, reason: .deadline), failure: nil)
        )
        XCTAssertNil(engine.nextTick(now: t0 - 3_600))
    }

    /// The owner's check: two minutes, the clock set back an hour. The end carries the deadline
    /// the card showed, which is later than the moment Apply dismissed through, so the card says
    /// why the mode ended.
    func testAnEndAfterTheClockWentBackIsShownOnTheCard() {
        var engine = KeepAwakeEngine()
        engine.readSteadyClock(1_000)
        _ = engine.arm(duration: 120, floorEnabled: true, now: t0, lidClosed: false)
        engine.readSteadyClock(1_120)
        let ended = engine.tick(now: t0 - 3_480, lidClosed: false).state
        XCTAssertEqual(ended, .ended(at: t0 + 120, reason: .deadline))
        XCTAssertEqual(
            KeepAwakeCopy.status(registration: .ready, state: ended, dismissedThrough: t0.timeIntervalSince1970, now: t0 - 3_480),
            .ended(at: t0 + 120, reason: .deadline)
        )
    }

    func testAClockSetForwardStillEndsTheModeAtItsDeadline() {
        var engine = armedEngine()
        engine.readSteadyClock(1_060)
        XCTAssertEqual(engine.tick(now: t0 + 7_260, lidClosed: false).state, .ended(at: t0 + 7_200, reason: .deadline))
    }

    /// Nobody touched the clock: the end is the deadline the card showed, whichever of the two
    /// clocks gets there first by a few milliseconds.
    func testWithTheClocksInStepTheEndIsTheDeadline() {
        var early = armedEngine()
        early.readSteadyClock(8_200)
        XCTAssertEqual(early.tick(now: t0 + 7_199.995, lidClosed: false).state, .ended(at: t0 + 7_200, reason: .deadline))

        var late = armedEngine()
        late.readSteadyClock(8_230)
        XCTAssertEqual(late.tick(now: t0 + 7_230, lidClosed: false).state, .ended(at: t0 + 7_200, reason: .deadline))

        var before = armedEngine()
        before.readSteadyClock(8_199)
        XCTAssertTrue(before.tick(now: t0 + 7_199, lidClosed: false).state.isArmed)
        XCTAssertEqual(before.nextTick(now: t0 + 7_199), t0 + 7_200)
    }

    /// Apply an hour in, for two more hours; then the clock goes back five.
    func testAnApplyWhileArmedCountsFromTheNewApply() {
        var engine = armedEngine()
        engine.readSteadyClock(4_600)
        _ = engine.arm(duration: 7_200, floorEnabled: true, now: t0 + 3_600, lidClosed: false)
        let rearmed = KeepAwakeState.armed(deadline: t0 + 10_800, floorEnabled: true)
        engine.readSteadyClock(8_200)
        XCTAssertEqual(engine.tick(now: t0 - 10_800, lidClosed: false).state, rearmed, "the first Apply's time is no bound any more")
        engine.readSteadyClock(11_799)
        XCTAssertEqual(engine.tick(now: t0 - 7_201, lidClosed: false).state, rearmed)
        engine.readSteadyClock(11_800)
        XCTAssertEqual(engine.tick(now: t0 - 7_200, lidClosed: false).state, .ended(at: t0 + 10_800, reason: .deadline))
    }

    func testTheSwitchesDoNotRestartTheCount() {
        var engine = armedEngine()
        engine.readSteadyClock(4_600)
        _ = engine.setFloor(enabled: false, now: t0 + 3_600, lidClosed: false)
        _ = engine.setThermalGuard(enabled: false, now: t0 + 3_600, lidClosed: false)
        engine.readSteadyClock(8_199)
        XCTAssertEqual(engine.tick(now: t0 - 3_601, lidClosed: false).state, .armed(deadline: t0 + 7_200, floorEnabled: false))
        engine.readSteadyClock(8_200)
        XCTAssertEqual(engine.tick(now: t0 - 3_600, lidClosed: false).state, .ended(at: t0 + 7_200, reason: .deadline))
    }

    /// Without a reading to count from, the wall deadline is the only bound, and a reading that
    /// comes later ends nothing.
    func testWithoutAReadingAtApplyOnlyTheDeadlineEndsTheMode() {
        var engine = KeepAwakeEngine()
        _ = engine.arm(duration: 7_200, floorEnabled: true, now: t0, lidClosed: false)
        XCTAssertEqual(engine.nextTick(now: t0), t0 + 60)
        engine.readSteadyClock(50_000)
        XCTAssertTrue(engine.tick(now: t0 - 3_600, lidClosed: false).state.isArmed)
        XCTAssertEqual(engine.nextTick(now: t0 - 3_600), t0 - 3_540)
        XCTAssertEqual(engine.tick(now: t0 + 7_200, lidClosed: false).state, .ended(at: t0 + 7_200, reason: .deadline))
    }

    // MARK: - The service

    /// Started and armed at t0 with the steady clock at 1 000; the calls so far are forgotten.
    private func armed(_ fake: FakeKeepAwakeMachine, seconds: TimeInterval = 7_200, file: KeepAwakeStateFile? = nil) async -> KeepAwakeService {
        fake.with { $0.steady = 1_000 }
        let service = KeepAwakeService(machine: fake.machine(), stateFile: file ?? stateFile())
        _ = await service.start(now: t0)
        _ = await service.arm(seconds: seconds, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.scheduled = []; $0.exits = [] }
        return service
    }

    /// Ninety seconds with the lid closed; the clock goes back an hour right after Apply. The
    /// uptime timer delivers the ticks (`WallClockScheduler`), the second when the time is up.
    func testTheTickTheServiceAsksForEndsTheMode() async {
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.lid = closedLid }
        let service = await armed(fake, seconds: 90)
        fake.with { $0.steady = 1_060 }
        let running = await service.tick(now: t0 - 3_540)
        XCTAssertEqual(running.state, .armed(deadline: t0 + 90, floorEnabled: true), "the reply's deadline does not move")
        XCTAssertEqual(fake.with { $0.scheduled }, [t0 - 3_510])
        XCTAssertEqual(fake.with { $0.calls }, [])
        fake.with { $0.steady = 1_090 }
        let ended = await service.tick(now: t0 - 3_510)
        XCTAssertEqual(
            ended,
            KeepAwakeReply(state: .ended(at: t0 + 90, reason: .deadline), failure: nil, thermal: .nominal, thermalGuard: true)
        )
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read", "sleepnow"])
        XCTAssertEqual(fake.with { $0.scheduled }, [t0 - 3_510, nil])
        XCTAssertEqual(stateFile().load(), .ended(at: t0 + 90, reason: .deadline))
    }

    /// Whatever reaches the service first after the time is up ends the mode, for the deadline.
    func testEveryInputEndsAModeWhoseTimeHasPassed() async {
        let inputs: [(name: String, send: @Sendable (KeepAwakeService, Date) async -> Void)] = [
            ("tick", { service, now in _ = await service.tick(now: now) }),
            ("state", { service, now in _ = await service.state(now: now) }),
            ("power", { service, now in _ = await service.powerChanged(now: now) }),
            ("thermal", { service, now in _ = await service.thermalChanged(now: now) }),
            ("floor", { service, now in _ = await service.setFloor(enabled: false, now: now) }),
            ("guard", { service, now in _ = await service.setThermalGuard(enabled: false, now: now) }),
            ("disarm", { service, now in _ = await service.disarm(now: now) }),
            ("terminate", { service, now in await service.terminate(now: now) }),
        ]
        for input in inputs {
            let fake = FakeKeepAwakeMachine()
            fake.with { $0.power = KeepAwakePower(onBattery: false, percent: 80) }
            let file = stateFile("\(input.name).json")
            let service = await armed(fake, file: file)
            fake.with { $0.steady = 8_200 }
            await input.send(service, t0 - 3_600)
            XCTAssertEqual(file.load(), .ended(at: t0 + 7_200, reason: .deadline), input.name)
            XCTAssertEqual(fake.with { $0.flag }, .cleared, input.name)
        }
    }

    /// An Apply that pmset refuses rolls back to the old mode, and to the old mode's time.
    func testAnApplyPmsetRefusesLeavesTheOldModesTimeCounting() async {
        let fake = FakeKeepAwakeMachine()
        let service = await armed(fake)
        let old = KeepAwakeState.armed(deadline: t0 + 7_200, floorEnabled: true)
        fake.with { $0.steady = 4_600; $0.failSetsRemaining = 1 }
        let refused = await service.arm(seconds: 1_800, floorEnabled: true, now: t0 + 3_600)
        XCTAssertEqual(refused.state, old)
        XCTAssertEqual(refused.failure, .commandFailed(command: "pmset", status: 1))
        // The clock goes back three hours. The refused half hour is over, the old two are not.
        fake.with { $0.steady = 6_400 }
        let running = await service.tick(now: t0 - 5_400)
        XCTAssertEqual(running.state, old)
        fake.with { $0.steady = 8_200 }
        let ended = await service.tick(now: t0 - 3_600)
        XCTAssertEqual(ended.state, .ended(at: t0 + 7_200, reason: .deadline))
    }

    /// The bytes on disk are 4.4.0's: the reading stays in the helper that took it.
    func testTheFileSaysNothingOfTheElapsedTime() async throws {
        _ = await armed(FakeKeepAwakeMachine())
        XCTAssertEqual(
            String(decoding: try Data(contentsOf: stateFile().url), as: UTF8.self),
            #"{"ownsFlag":true,"state":{"armed":{"deadline":1793007200,"floorEnabled":true}},"version":1}"#
        )
    }

    // MARK: - The reading

    func testNanosecondsReadAsSeconds() {
        XCTAssertEqual(KeepAwakeReadings.steadyClock(nanoseconds: { 1_500_000_000 }), 1.5)
        XCTAssertEqual(KeepAwakeReadings.steadyClock(nanoseconds: { 0 }), 0)
    }

    /// The live reading is the raw monotonic clock: it cannot be set, and by its man page it goes
    /// on while the Mac sleeps, as the deadline does. An uptime clock would fall short here on any
    /// Mac that has slept since it started.
    func testTheLiveReadingIsTheClockNobodyCanSet() {
        let before = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
        let reading = KeepAwakeReadings.steadyClock()
        let after = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
        XCTAssertGreaterThanOrEqual(reading, before)
        XCTAssertLessThanOrEqual(reading, after)
    }
}
