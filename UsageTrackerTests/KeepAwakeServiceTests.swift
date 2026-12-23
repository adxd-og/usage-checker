import XCTest
@testable import Omelette

/// pmset, the lid, the battery and the tick timer, faked. `flag` is what `pmset -g` reads;
/// a set with status 0 moves it unless `setTakes` is false; `sleepStatus` is what
/// `pmset sleepnow` exits with.
final class FakeKeepAwakeMachine: @unchecked Sendable {
    struct Storage {
        var calls: [String] = []
        var scheduled: [Date?] = []
        var flag: KeepAwakeFlagReading = .neverSet
        var setStatus: Int32 = 0
        var setTakes = true
        var sleepStatus: Int32 = 0
        /// This Mac's reading: lid open, closing it would sleep.
        var lid = KeepAwakeLid(closed: false, causesSleep: true)
        /// False while the registry does not answer: the reading is nil, whatever `lid` holds.
        var lidReadable = true
        var power: KeepAwakePower?
        /// What `ProcessInfo.thermalState` reads; never recorded in `calls`.
        var thermal: KeepAwakeThermalLevel = .nominal
        /// What the clock nobody can set reads, in seconds. A test that moves `now` alone leaves
        /// it, so only the wall deadline can end its mode; never recorded in `calls`.
        var steady: TimeInterval = 0
        var exits: [Date?] = []
        var terminations: [Int32] = []
        var pauses: [TimeInterval] = []
        var failSetsRemaining = 0
    }
    private let lock = NSLock()
    private var storage = Storage()

    func with<T>(_ body: (inout Storage) -> T) -> T { lock.withLock { body(&storage) } }

    func machine() -> KeepAwakeMachine {
        KeepAwakeMachine(
            setSleepDisabled: { value in
                self.with { s in
                    s.calls.append("set \(value ? 1 : 0)")
                    let status: Int32 = s.failSetsRemaining > 0 ? 1 : s.setStatus
                    if s.failSetsRemaining > 0 { s.failSetsRemaining -= 1 }
                    if status == 0, s.setTakes { s.flag = value ? .set : .cleared }
                    return KeepAwakeCommandResult(status: status, output: "")
                }
            },
            readSleepDisabled: { self.with { s in s.calls.append("read"); return s.flag } },
            sleepNow: { self.with { s in s.calls.append("sleepnow"); return KeepAwakeCommandResult(status: s.sleepStatus, output: "") } },
            lid: { self.with { $0.lidReadable ? $0.lid : nil } },
            power: { self.with { $0.power } },
            thermal: { self.with { $0.thermal } },
            steadyClock: { self.with { $0.steady } },
            schedule: { date in self.with { $0.scheduled.append(date) } },
            scheduleExit: { date in self.with { $0.exits.append(date) } },
            terminate: { status in self.with { $0.terminations.append(status) } },
            pause: { seconds in self.with { $0.pauses.append(seconds) } }
        )
    }
}

/// Spec 2026-10-26 § Helper: the daemon wires the engine to `pmset -a disablesleep <0|1>`
/// (reading back `pmset -g`), a one-minute wall-clock tick and power notifications; every
/// transition writes the state file; a pmset failure comes back as an error. Plan Task 9
/// rules 1–8, with review C4 (an owed sleep survives a failed clear) and C5 (a start reads
/// the flag before clearing it).
final class KeepAwakeServiceTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeepAwakeServiceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var stateFile: KeepAwakeStateFile {
        KeepAwakeStateFile(url: directory.appendingPathComponent("keepawake.json"))
    }

    /// A service past its start, with the start's calls forgotten.
    private func started(_ fake: FakeKeepAwakeMachine) async -> KeepAwakeService {
        let service = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        _ = await service.start(now: t0)
        fake.with { $0.calls = []; $0.scheduled = []; $0.exits = [] }
        return service
    }

    func testStartClearsTheFlagEvenWhenNothingWasArmed() async {
        let fake = FakeKeepAwakeMachine()
        let service = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        let reply = await service.start(now: t0)
        XCTAssertEqual(reply, KeepAwakeReply(state: .idle, failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["read", "set 0", "read"], "the flag is read before the clear (C5)")
        XCTAssertEqual(fake.with { $0.scheduled }, [nil])
    }

    /// V3 (supersedes C5's "always clear"): a set flag the file does not claim — Sleepless, or
    /// `sudo pmset -a disablesleep 1` — is not the helper's. Its start on an app launch leaves
    /// it, ends nothing, sleeps nothing with the lid closed, and lets the daemon go idle.
    func testAStartLeavesAFlagItDidNotSetAlone() async throws {
        try Data("not json".utf8).write(to: stateFile.url)
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .set; $0.lid = KeepAwakeLid(closed: true, causesSleep: true) }
        let service = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        let reply = await service.start(now: t0)
        XCTAssertEqual(reply, KeepAwakeReply(state: .idle, failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["read"], "no set 0, no sleepnow")
        XCTAssertEqual(fake.with { $0.flag }, .set)
        XCTAssertEqual(fake.with { $0.scheduled }, [nil])
        XCTAssertEqual(fake.with { $0.exits }, [t0 + 60], "nothing of its own to hold: idle")
        XCTAssertEqual(stateFile.load(), .idle)
    }

    func testAStartWithTheFlagClearNeverSleeps() async throws {
        try stateFile.save(.armed(deadline: t0 + 3_600, floorEnabled: true))
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .cleared; $0.lid = KeepAwakeLid(closed: true, causesSleep: true) }
        let service = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        _ = await service.start(now: t0)
        XCTAssertEqual(fake.with { $0.calls }, ["read", "set 0", "read"])
    }

    func testStartAfterACrashWhileArmedEndsTheModeAsRestarted() async throws {
        try stateFile.save(.armed(deadline: t0 + 3_600, floorEnabled: true))
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .set }
        let service = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        let reply = await service.start(now: t0)
        XCTAssertEqual(reply, KeepAwakeReply(state: .ended(at: t0, reason: .restarted), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(stateFile.load(), .ended(at: t0, reason: .restarted))
        XCTAssertEqual(fake.with { $0.flag }, .cleared)
    }

    func testArmSetsTheFlagReadsItBackAndTicksWithinAMinute() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        let reply = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        XCTAssertEqual(reply, KeepAwakeReply(state: .armed(deadline: t0 + 7_200, floorEnabled: true), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 1", "read"])
        XCTAssertEqual(fake.with { $0.scheduled }, [t0 + 60])
        XCTAssertEqual(stateFile.load(), .armed(deadline: t0 + 7_200, floorEnabled: true))
    }

    func testAnArmTheFlagDoesNotTakeLeavesTheModeOffAndSaysWhy() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        fake.with { $0.setTakes = false }
        let reply = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        XCTAssertEqual(reply, KeepAwakeReply(state: .idle, failure: .readBack(expected: true), thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 1", "read", "set 0", "read"])
        XCTAssertEqual(fake.with { $0.scheduled }, [nil])
    }

    func testAPmsetFailureComesBackAsAnError() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        fake.with { $0.setStatus = 1 }
        let reply = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        XCTAssertEqual(reply, KeepAwakeReply(state: .idle, failure: .commandFailed(command: "pmset", status: 1), thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 1"], "F2: the helper held nothing, the rollback writes nothing")
        XCTAssertEqual(fake.with { $0.scheduled }, [t0 + 60], "the flag is unknown: clear it in a minute")
    }

    func testAnInvalidDurationNeverRunsPmset() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        let reply = await service.arm(seconds: 30, floorEnabled: true, now: t0)
        XCTAssertEqual(reply, KeepAwakeReply(state: .idle, failure: .invalidDuration, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, [])
        XCTAssertEqual(fake.with { $0.scheduled }, [])
    }

    func testATickBeforeTheDeadlineRunsNoPmset() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.scheduled = [] }
        let reply = await service.tick(now: t0 + 60)
        XCTAssertEqual(reply.state, .armed(deadline: t0 + 7_200, floorEnabled: true))
        XCTAssertEqual(fake.with { $0.calls }, [])
        XCTAssertEqual(fake.with { $0.scheduled }, [t0 + 120])
    }

    func testTheDeadlineClearsTheFlagAndSleepsWithTheLidClosed() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.scheduled = []; $0.lid = KeepAwakeLid(closed: true, causesSleep: true) }
        let reply = await service.tick(now: t0 + 120)
        XCTAssertEqual(reply, KeepAwakeReply(state: .ended(at: t0 + 120, reason: .deadline), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read", "sleepnow"])
        XCTAssertEqual(fake.with { $0.scheduled }, [nil])
        XCTAssertEqual(stateFile.load(), .ended(at: t0 + 120, reason: .deadline))
    }

    func testWithTheLidOpenTheDeadlineOnlyClearsTheFlag() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        fake.with { $0.calls = [] }
        _ = await service.tick(now: t0 + 120)
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read"])
    }

    /// D5 (session ruling): a closed lid in clamshell mode on an external display reads
    /// `AppleClamshellCausesSleep` No, and such a Mac is never put to sleep by us.
    func testOnAnExternalDisplayTheEndNeverSleepsTheMac() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.lid = KeepAwakeLid(closed: true, causesSleep: false) }
        let reply = await service.tick(now: t0 + 120)
        XCTAssertEqual(reply.state, .ended(at: t0 + 120, reason: .deadline))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read"])
    }

    func testSleepNowWaitsForTheFlagToReadClear() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.scheduled = []; $0.setTakes = false; $0.lid = KeepAwakeLid(closed: true, causesSleep: true) }
        let reply = await service.tick(now: t0 + 120)
        XCTAssertEqual(reply, KeepAwakeReply(state: .ended(at: t0 + 120, reason: .deadline), failure: .readBack(expected: false), thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read"])
        XCTAssertEqual(fake.with { $0.scheduled }, [t0 + 180])
    }

    func testABatteryNotificationBelowTheFloorEndsTheMode() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.power = KeepAwakePower(onBattery: true, percent: 24) }
        let reply = await service.powerChanged(now: t0 + 600)
        XCTAssertEqual(reply, KeepAwakeReply(state: .ended(at: t0 + 600, reason: .batteryFloor), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read"])
    }

    func testTheTickCatchesALowBatteryTheNotificationMissed() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        fake.with { $0.power = KeepAwakePower(onBattery: true, percent: 20) }
        let reply = await service.tick(now: t0 + 60)
        XCTAssertEqual(reply.state, .ended(at: t0 + 60, reason: .batteryFloor))
    }

    func testWithTheFloorTurnedOffALowBatteryKeepsTheModeOn() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        fake.with { $0.calls = [] }
        let off = await service.setFloor(enabled: false, now: t0 + 30)
        XCTAssertEqual(off.state, .armed(deadline: t0 + 7_200, floorEnabled: false))
        XCTAssertEqual(fake.with { $0.calls }, [], "the flag is already on")
        fake.with { $0.power = KeepAwakePower(onBattery: true, percent: 5) }
        let reply = await service.powerChanged(now: t0 + 60)
        XCTAssertEqual(reply.state, .armed(deadline: t0 + 7_200, floorEnabled: false))
    }

    /// Tester F1: nothing armed and a clear that read back — the helper holds nothing, so a
    /// disarm writes no flag and still answers the state.
    func testDisarmWhileIdleAndHoldingNothingWritesNoFlag() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        let reply = await service.disarm(now: t0)
        XCTAssertEqual(reply, KeepAwakeReply(state: .idle, failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, [])
    }

    /// Review C4: with the lid closed, the sleep the failed clear could not deliver is owed and
    /// runs once the retry reads clear.
    func testAClearThatFailsIsRetriedOnTheNextTickAndTheOwedSleepFollows() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.scheduled = []; $0.setStatus = 1; $0.lid = KeepAwakeLid(closed: true, causesSleep: true) }
        let failed = await service.tick(now: t0 + 120)
        XCTAssertEqual(failed, KeepAwakeReply(state: .ended(at: t0 + 120, reason: .deadline), failure: .commandFailed(command: "pmset", status: 1), thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0"], "no sleepnow while the flag is still on")
        XCTAssertEqual(fake.with { $0.scheduled }, [t0 + 180])
        fake.with { $0.calls = []; $0.scheduled = []; $0.setStatus = 0 }
        let retried = await service.tick(now: t0 + 180)
        XCTAssertEqual(retried, KeepAwakeReply(state: .ended(at: t0 + 120, reason: .deadline), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read", "sleepnow"])
        XCTAssertEqual(fake.with { $0.scheduled }, [nil])
    }

    func testAnOwedSleepIsDroppedWhenTheLidOpens() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        fake.with { $0.setStatus = 1; $0.lid = KeepAwakeLid(closed: true, causesSleep: true) }
        _ = await service.tick(now: t0 + 120)
        fake.with { $0.calls = []; $0.scheduled = []; $0.setStatus = 0; $0.lid = KeepAwakeLid(closed: false, causesSleep: true) }
        _ = await service.tick(now: t0 + 180)
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read"])
        XCTAssertEqual(fake.with { $0.scheduled }, [nil], "nothing owed any more")
    }

    func testAFailedSleepnowStaysOwedWhileTheLidStaysClosed() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.scheduled = []; $0.sleepStatus = 1; $0.lid = KeepAwakeLid(closed: true, causesSleep: true) }
        _ = await service.tick(now: t0 + 120)
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read", "sleepnow"])
        XCTAssertEqual(fake.with { $0.scheduled }, [t0 + 180], "the sleep is still owed: tick again")
        fake.with { $0.calls = []; $0.scheduled = []; $0.sleepStatus = 0 }
        _ = await service.tick(now: t0 + 180)
        XCTAssertEqual(fake.with { $0.calls }, ["sleepnow"], "the flag is already clear")
        XCTAssertEqual(fake.with { $0.scheduled }, [nil])
    }

    func testEveryTransitionIsWrittenToTheStateFile() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        XCTAssertEqual(stateFile.load(), .armed(deadline: t0 + 7_200, floorEnabled: true))
        _ = await service.disarm(now: t0 + 60)
        XCTAssertEqual(stateFile.load(), .ended(at: t0 + 60, reason: .cancelled))
        let next = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        let reply = await next.start(now: t0 + 120)
        XCTAssertEqual(reply.state, .ended(at: t0 + 60, reason: .cancelled))
    }

    func testStateAfterTheDeadlineEndsTheModeWithoutWaitingForATick() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        let early = await service.state(now: t0 + 30)
        XCTAssertEqual(early.state, .armed(deadline: t0 + 120, floorEnabled: true))
        let late = await service.state(now: t0 + 125)
        XCTAssertEqual(late.state, .ended(at: t0 + 120, reason: .deadline))
    }

    // MARK: - Idle exit (session ruling on D7; review C2): not armed, nothing owed, no open
    // connection → the actor itself exits with 0 after 60 s; launchd starts it again on demand.

    func testAStartThatLeavesItIdleExitsAMinuteLater() async {
        let fake = FakeKeepAwakeMachine()
        let service = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        _ = await service.start(now: t0)
        XCTAssertEqual(fake.with { $0.exits }, [t0 + 60])
        await service.exitIfIdle(now: t0 + 59)
        XCTAssertEqual(fake.with { $0.terminations }, [])
        await service.exitIfIdle(now: t0 + 60)
        XCTAssertEqual(fake.with { $0.terminations }, [0])
    }

    func testAnArmedDaemonStaysAndTheEndLetsItGoAMinuteLater() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        XCTAssertEqual(fake.with { $0.exits }, [nil])
        await service.exitIfIdle(now: t0 + 119)
        XCTAssertEqual(fake.with { $0.terminations }, [])
        _ = await service.tick(now: t0 + 120)
        XCTAssertEqual(fake.with { $0.exits }, [nil, t0 + 180])
        await service.exitIfIdle(now: t0 + 180)
        XCTAssertEqual(fake.with { $0.terminations }, [0])
    }

    func testAnOwedClearHoldsTheDaemonUntilItTakes() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        fake.with { $0.exits = []; $0.setStatus = 1 }
        _ = await service.tick(now: t0 + 120)
        XCTAssertEqual(fake.with { $0.exits }, [nil])
        await service.exitIfIdle(now: t0 + 600)
        XCTAssertEqual(fake.with { $0.terminations }, [])
        fake.with { $0.setStatus = 0 }
        _ = await service.tick(now: t0 + 180)
        XCTAssertEqual(fake.with { $0.exits }, [nil, t0 + 240])
    }

    /// C4's owed sleep keeps the daemon (and its tick) alive too.
    func testAnOwedSleepHoldsTheDaemonUntilItRuns() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        fake.with { $0.sleepStatus = 1; $0.lid = KeepAwakeLid(closed: true, causesSleep: true) }
        _ = await service.tick(now: t0 + 120)
        await service.exitIfIdle(now: t0 + 600)
        XCTAssertEqual(fake.with { $0.terminations }, [])
        fake.with { $0.sleepStatus = 0 }
        _ = await service.tick(now: t0 + 180)
        XCTAssertEqual(fake.with { $0.exits }, [nil, nil, t0 + 240])
    }

    func testAnOpenConnectionHoldsItAndClosingItStartsTheMinuteAgain() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        await service.connectionOpened(id: 1, now: t0 + 10)
        XCTAssertEqual(fake.with { $0.exits }, [nil])
        await service.exitIfIdle(now: t0 + 120)
        XCTAssertEqual(fake.with { $0.terminations }, [])
        await service.connectionClosed(id: 1, now: t0 + 20)
        XCTAssertEqual(fake.with { $0.exits }, [nil, t0 + 80])
        await service.exitIfIdle(now: t0 + 79)
        XCTAssertEqual(fake.with { $0.terminations }, [])
        await service.exitIfIdle(now: t0 + 80)
        XCTAssertEqual(fake.with { $0.terminations }, [0])
    }

    func testTwoConnectionsHoldItUntilBothClose() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        await service.connectionOpened(id: 1, now: t0)
        await service.connectionOpened(id: 2, now: t0 + 1)
        await service.connectionClosed(id: 1, now: t0 + 2)
        XCTAssertEqual(fake.with { $0.exits }, [nil, nil, nil])
        await service.connectionClosed(id: 2, now: t0 + 3)
        XCTAssertEqual(fake.with { $0.exits }, [nil, nil, nil, t0 + 63])
    }

    func testEveryCallWhileIdleStartsTheMinuteAgain() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.state(now: t0 + 30)
        XCTAssertEqual(fake.with { $0.exits }, [t0 + 90])
        await service.exitIfIdle(now: t0 + 60)
        XCTAssertEqual(fake.with { $0.terminations }, [])
    }

    /// C2: the exit timer was armed for t0 + 60; an app connection and an arm land first.
    /// The timer still fires, and the actor, re-checking, does not exit.
    func testAnArmThatLandsBeforeTheExitTimerFiresNeverTerminates() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        await service.connectionOpened(id: 1, now: t0 + 50)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0 + 55)
        await service.connectionClosed(id: 1, now: t0 + 56)
        await service.exitIfIdle(now: t0 + 60)
        await service.exitIfIdle(now: t0 + 3_600)
        XCTAssertEqual(fake.with { $0.terminations }, [])
        XCTAssertEqual(fake.with { $0.flag }, .set)
    }

    // MARK: - Review C3: SIGTERM (unload, Login Items switch, unregister); P1a: retries, then exit 1

    func testATerminateWhileArmedClearsSavesStoppedAndExits() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.lid = KeepAwakeLid(closed: true, causesSleep: true) }
        await service.terminate(now: t0 + 60)
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read"], "cleared, and no sleepnow")
        XCTAssertEqual(stateFile.load(), .ended(at: t0 + 60, reason: .stopped))
        XCTAssertNil(stateFile.loadFailure())
        XCTAssertEqual(fake.with { $0.pauses }, [])
        XCTAssertEqual(fake.with { $0.terminations }, [0])
    }

    /// P1a: the flag still reads 1 after three tries, 2 s apart — record why and exit 1, so
    /// launchd restarts a still-loaded job and its start clears again.
    func testATerminateWhoseClearFailsThreeTimesExitsNonZeroAndSavesTheFailure() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.setTakes = false }
        await service.terminate(now: t0 + 60)
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read", "set 0", "read", "set 0", "read"])
        XCTAssertEqual(fake.with { $0.pauses }, [2, 2])
        XCTAssertEqual(stateFile.load(), .ended(at: t0 + 60, reason: .stopped))
        XCTAssertEqual(stateFile.loadFailure(), .readBack(expected: false))
        XCTAssertEqual(fake.with { $0.terminations }, [1])
    }

    func testATerminateWhoseClearTakesOnTheSecondTryExitsZero() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.failSetsRemaining = 1 }
        await service.terminate(now: t0 + 60)
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "set 0", "read"])
        XCTAssertEqual(fake.with { $0.pauses }, [2])
        XCTAssertNil(stateFile.loadFailure())
        XCTAssertEqual(fake.with { $0.terminations }, [0])
    }

    func testATerminateWhileIdleJustExits() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        await service.terminate(now: t0)
        XCTAssertEqual(fake.with { $0.calls }, [])
        XCTAssertEqual(fake.with { $0.terminations }, [0])
    }

    func testATerminateWithAClearStillOwedTriesItOnceMore() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        fake.with { $0.setStatus = 1 }
        _ = await service.tick(now: t0 + 120)
        fake.with { $0.calls = []; $0.setStatus = 0 }
        await service.terminate(now: t0 + 130)
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read"])
        XCTAssertEqual(fake.with { $0.terminations }, [0])
    }

    // MARK: - Fix round 1: Apply and the floor switch read the battery afresh (§ Behaviour,
    // Battery floor: "on battery and below 25 %"; a missed notification must not end them)

    func testAStaleLowReadingCannotEndAnApplyMadeOnTheCharger() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        fake.with { $0.power = KeepAwakePower(onBattery: true, percent: 10) }
        _ = await service.powerChanged(now: t0)
        fake.with { $0.power = KeepAwakePower(onBattery: false, percent: 10); $0.calls = [] }
        let reply = await service.arm(seconds: 7_200, floorEnabled: true, now: t0 + 60)
        XCTAssertEqual(reply, KeepAwakeReply(state: .armed(deadline: t0 + 7_260, floorEnabled: true), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 1", "read"])
    }

    func testAStaleLowReadingCannotEndTheModeWhenTheFloorIsTurnedOnOnTheCharger() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: false, now: t0)
        fake.with { $0.power = KeepAwakePower(onBattery: true, percent: 10) }
        _ = await service.powerChanged(now: t0 + 60)
        fake.with { $0.power = KeepAwakePower(onBattery: false, percent: 10); $0.calls = [] }
        let reply = await service.setFloor(enabled: true, now: t0 + 120)
        XCTAssertEqual(reply, KeepAwakeReply(state: .armed(deadline: t0 + 7_200, floorEnabled: true), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, [], "the flag is already on")
    }

    /// The fresh reading can still end the mode: low on battery, the floor on, the lid closed.
    func testAnApplyBelowTheFloorOnBatteryEndsTheOldModeAndSleepsAClosedMac() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: false, now: t0)
        fake.with { $0.calls = []; $0.lid = KeepAwakeLid(closed: true, causesSleep: true); $0.power = KeepAwakePower(onBattery: true, percent: 10) }
        let reply = await service.arm(seconds: 3_600, floorEnabled: true, now: t0 + 60)
        XCTAssertEqual(reply, KeepAwakeReply(state: .ended(at: t0 + 60, reason: .batteryFloor), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read", "sleepnow"])
    }

    // MARK: - Fix round 4: connections carry an id, so an open and a close may land in any order

    /// The listener reports both from unordered tasks. A close that lands before its open is a
    /// connection already gone: once the late open lands, nothing holds the daemon.
    func testAConnectionWhoseCloseLandsFirstHoldsNothingOnceItsOpenLands() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        await service.connectionClosed(id: 7, now: t0 + 1)
        XCTAssertEqual(fake.with { $0.exits }, [t0 + 61])
        await service.connectionOpened(id: 7, now: t0 + 2)
        XCTAssertEqual(fake.with { $0.exits }, [t0 + 61, t0 + 62])
        await service.exitIfIdle(now: t0 + 62)
        XCTAssertEqual(fake.with { $0.terminations }, [0])
    }

    /// The early close is remembered once: the same id opening again later is a new, live
    /// connection and holds the daemon.
    func testAnEarlyCloseCancelsOnlyItsOwnOpen() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        await service.connectionClosed(id: 3, now: t0)
        await service.connectionOpened(id: 3, now: t0 + 1)
        await service.connectionOpened(id: 4, now: t0 + 2)
        await service.connectionOpened(id: 3, now: t0 + 3)
        await service.connectionClosed(id: 4, now: t0 + 4)
        XCTAssertEqual(fake.with { $0.exits }.last ?? nil, nil, "connection 3 is open")
        await service.exitIfIdle(now: t0 + 3_600)
        XCTAssertEqual(fake.with { $0.terminations }, [])
        await service.connectionClosed(id: 3, now: t0 + 5)
        XCTAssertEqual(fake.with { $0.exits }.last ?? nil, t0 + 65)
    }

    // MARK: - Whole-branch review W1: an owed sleep (C4) survives a daemon restart

    /// The debt rides in the state file beside the state; a file written without it (every
    /// file before this fix, and every save with nothing owed) owes nothing.
    func testTheStateFileKeepsAnOwedSleepAndAFileWithoutOneOwesNothing() throws {
        try stateFile.save(.ended(at: t0, reason: .deadline), sleepOwed: true)
        XCTAssertTrue(stateFile.loadSleepOwed())
        XCTAssertEqual(stateFile.load(), .ended(at: t0, reason: .deadline))
        try stateFile.save(.ended(at: t0, reason: .deadline))
        XCTAssertFalse(stateFile.loadSleepOwed())
        let written = try String(contentsOf: stateFile.url, encoding: .utf8)
        XCTAssertFalse(written.contains("sleepOwed"), "nothing owed keeps the old shape: \(written)")
        try Data(#"{"state":{"armed":{"deadline":1793003600,"floorEnabled":true}},"version":1}"#.utf8).write(to: stateFile.url)
        XCTAssertFalse(stateFile.loadSleepOwed())
        XCTAssertEqual(stateFile.load(), .armed(deadline: Date(timeIntervalSince1970: 1_793_003_600), floorEnabled: true))
    }

    /// The deadline passes with the lid closed: the clear takes, `pmset sleepnow` fails, and
    /// the service owes the sleep (on disk too).
    private func owingASleep(_ fake: FakeKeepAwakeMachine) async -> KeepAwakeService {
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.sleepStatus = 1; $0.lid = KeepAwakeLid(closed: true, causesSleep: true) }
        let reply = await service.tick(now: t0 + 120)
        XCTAssertEqual(reply, KeepAwakeReply(state: .ended(at: t0 + 120, reason: .deadline), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read", "sleepnow"])
        XCTAssertTrue(stateFile.loadSleepOwed(), "the debt is on disk")
        fake.with { $0.calls = []; $0.scheduled = []; $0.exits = []; $0.sleepStatus = 0 }
        return service
    }

    /// W1: the daemon died before its retry tick. The restarted one finds the flag already
    /// clear (so C5 alone would not sleep) and the lid still closed: it pays the debt once.
    func testAnOwedSleepSurvivesARestartAndRunsWithTheLidStillClosed() async {
        let fake = FakeKeepAwakeMachine()
        _ = await owingASleep(fake)
        let restarted = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        let reply = await restarted.start(now: t0 + 150)
        XCTAssertEqual(reply, KeepAwakeReply(state: .ended(at: t0 + 120, reason: .deadline), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["read", "set 0", "read", "sleepnow"])
        XCTAssertFalse(stateFile.loadSleepOwed(), "paid")
        XCTAssertEqual(fake.with { $0.scheduled }, [nil])
    }

    func testAnOwedSleepFoundAtARestartWithTheLidOpenIsDropped() async {
        let fake = FakeKeepAwakeMachine()
        _ = await owingASleep(fake)
        fake.with { $0.lid = KeepAwakeLid(closed: false, causesSleep: true) }
        let restarted = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        _ = await restarted.start(now: t0 + 150)
        XCTAssertEqual(fake.with { $0.calls }, ["read", "set 0", "read"])
        XCTAssertFalse(stateFile.loadSleepOwed(), "dropped")
        XCTAssertEqual(fake.with { $0.exits }, [t0 + 210], "nothing owed: idle")
    }

    /// Rule 6: paying the debt changes no state, and the file still loses it.
    func testAnOwedSleepPaidOnALaterTickLeavesTheFile() async {
        let fake = FakeKeepAwakeMachine()
        let service = await owingASleep(fake)
        _ = await service.tick(now: t0 + 180)
        XCTAssertEqual(fake.with { $0.calls }, ["sleepnow"])
        XCTAssertFalse(stateFile.loadSleepOwed())
    }

    /// Rule 10 never sleeps: a stop drops the debt from the file too, so the next start does
    /// not sleep a Mac whose daemon launchd stopped.
    func testATerminateDropsAnOwedSleepFromTheFile() async {
        let fake = FakeKeepAwakeMachine()
        let service = await owingASleep(fake)
        await service.terminate(now: t0 + 130)
        XCTAssertEqual(fake.with { $0.terminations }, [0])
        XCTAssertFalse(stateFile.loadSleepOwed())
        let next = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        _ = await next.start(now: t0 + 600)
        XCTAssertEqual(fake.with { $0.calls }, ["read", "set 0", "read"])
    }

    // MARK: - Reviewer V3: the start clears only the helper's own flag

    private let closedLid = KeepAwakeLid(closed: true, causesSleep: true)

    func testAStartKeepsAnEndedModeAndAFlagSetElsewhere() async throws {
        try stateFile.save(.ended(at: t0 - 60, reason: .deadline))
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .set; $0.lid = closedLid }
        let service = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        let reply = await service.start(now: t0)
        XCTAssertEqual(reply, KeepAwakeReply(state: .ended(at: t0 - 60, reason: .deadline), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["read"])
        XCTAssertEqual(fake.with { $0.flag }, .set)
        XCTAssertEqual(stateFile.load(), .ended(at: t0 - 60, reason: .deadline))
    }

    /// As before V3: an armed mode on file makes a set flag the helper's.
    func testAStartAfterACrashWhileArmedWithTheLidClosedClearsAndSleeps() async throws {
        try stateFile.save(.armed(deadline: t0 + 3_600, floorEnabled: true))
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .set; $0.lid = closedLid }
        let service = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        let reply = await service.start(now: t0)
        XCTAssertEqual(reply, KeepAwakeReply(state: .ended(at: t0, reason: .restarted), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["read", "set 0", "read", "sleepnow"])
    }

    /// A sleep still owed (W1) says the last mode ended on a closed lid: the flag is the
    /// helper's to clear before the sleep.
    func testAnOwedSleepMakesASetFlagTheHelpersToClearThenSleep() async throws {
        try stateFile.save(.ended(at: t0 - 60, reason: .deadline), sleepOwed: true)
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .set; $0.lid = closedLid }
        let service = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        _ = await service.start(now: t0)
        XCTAssertEqual(fake.with { $0.calls }, ["read", "set 0", "read", "sleepnow"])
        XCTAssertFalse(stateFile.loadSleepOwed())
    }

    /// What the state file said each time pmset was asked to set the flag.
    private final class FileAtEachSet: @unchecked Sendable {
        struct Entry: Equatable { var value: Bool; var file: KeepAwakeState? }
        private let lock = NSLock()
        private var storage: [Entry] = []
        var entries: [Entry] { lock.withLock { storage } }
        func record(_ entry: Entry) { lock.withLock { storage.append(entry) } }
    }

    /// The crash window C5 guarded: the file says armed before the flag goes on, so a crash
    /// between the two leaves "armed" on file, and the next start clears the flag as its own.
    func testAnArmWritesTheArmedStateBeforeItSetsTheFlag() async {
        let fake = FakeKeepAwakeMachine()
        let file = stateFile
        let seen = FileAtEachSet()
        var machine = fake.machine()
        let inner = machine.setSleepDisabled
        machine.setSleepDisabled = { value in
            seen.record(.init(value: value, file: file.load()))
            return inner(value)
        }
        let service = KeepAwakeService(machine: machine, stateFile: file)
        _ = await service.start(now: t0)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        XCTAssertEqual(seen.entries.last, .init(value: true, file: .armed(deadline: t0 + 7_200, floorEnabled: true)))
    }

    /// A set that fails rolls the engine back, and the file with it. The helper held nothing,
    /// so the rollback writes no flag (F2); the refused set leaves the flag unknown, the
    /// helper's to clear.
    func testAnArmThatFailsWritesTheRolledBackStateAgain() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        fake.with { $0.failSetsRemaining = 1 }
        let reply = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        XCTAssertEqual(reply.state, .idle)
        XCTAssertEqual(fake.with { $0.calls }, ["set 1"])
        XCTAssertEqual(stateFile.load(), .idle)
        XCTAssertTrue(stateFile.loadOwnsFlag())
    }

    /// Rule 10: a flag the helper never set is not its to clear on the way out either.
    func testATerminateAfterAStartThatFoundAFlagSetElsewhereLeavesIt() async {
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .set }
        let service = await started(fake)
        await service.terminate(now: t0 + 60)
        XCTAssertEqual(fake.with { $0.calls }, [])
        XCTAssertEqual(fake.with { $0.flag }, .set)
        XCTAssertEqual(fake.with { $0.terminations }, [0])
    }

    /// Rule 10 (P1a) under V3: a stop that could not clear exits 1 so launchd restarts the job;
    /// the file says the helper still owns the flag, so that start clears it.
    func testAStopThatCouldNotClearLeavesItsFlagToTheNextStart() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        fake.with { $0.setTakes = false }
        await service.terminate(now: t0 + 60)
        XCTAssertEqual(fake.with { $0.terminations }, [1])
        XCTAssertTrue(stateFile.loadOwnsFlag())
        fake.with { $0.calls = []; $0.setTakes = true }
        let restarted = KeepAwakeService(machine: fake.machine(), stateFile: stateFile)
        _ = await restarted.start(now: t0 + 70)
        XCTAssertEqual(fake.with { $0.calls }, ["read", "set 0", "read"])
        XCTAssertEqual(fake.with { $0.flag }, .cleared)
        XCTAssertFalse(stateFile.loadOwnsFlag())
    }

    /// The deadline's clear fails with the lid open (no sleep owed): until a clear reads back,
    /// the file says the flag is the helper's, so a crash before the retry still clears it.
    func testTheFileOwnsTheFlagUntilAClearReadsBack() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 120, floorEnabled: true, now: t0)
        XCTAssertTrue(stateFile.loadOwnsFlag())
        fake.with { $0.setStatus = 1 }
        _ = await service.tick(now: t0 + 120)
        XCTAssertTrue(stateFile.loadOwnsFlag(), "the clear failed: still the helper's")
        fake.with { $0.setStatus = 0 }
        _ = await service.tick(now: t0 + 180)
        XCTAssertFalse(stateFile.loadOwnsFlag(), "read back clear: let go")
    }

    // MARK: - Tester F1, F2: a flag the helper did not set survives Cancel and a failed Apply

    /// F1: a Cancel that races in after a start over a flag set elsewhere writes nothing.
    func testADisarmAfterAStartOverAFlagSetElsewhereLeavesIt() async {
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .set }
        let service = await started(fake)
        let reply = await service.disarm(now: t0 + 10)
        XCTAssertEqual(reply, KeepAwakeReply(state: .idle, failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, [])
        XCTAssertEqual(fake.with { $0.flag }, .set)
    }

    /// F2: pmset refuses the Apply's "set 1" over a flag set elsewhere. The helper held
    /// nothing, so the rollback writes nothing, owns nothing and schedules no retry clear.
    func testAnApplyPmsetRefusesOverAFlagSetElsewhereLeavesIt() async {
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .set }
        let service = await started(fake)
        fake.with { $0.setStatus = 1 }
        let reply = await service.arm(seconds: 7_200, floorEnabled: true, now: t0 + 10)
        XCTAssertEqual(reply, KeepAwakeReply(state: .idle, failure: .commandFailed(command: "pmset", status: 1), thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 1"])
        XCTAssertEqual(fake.with { $0.flag }, .set)
        XCTAssertEqual(fake.with { $0.scheduled }, [nil], "no retry clear")
        XCTAssertEqual(stateFile.load(), .idle)
        XCTAssertFalse(stateFile.loadOwnsFlag())
    }

    /// Unchanged by F1: Cancel of an armed mode clears the helper's flag.
    func testADisarmOfAnArmedModeClearsTheFlag() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        fake.with { $0.calls = [] }
        let reply = await service.disarm(now: t0 + 60)
        XCTAssertEqual(reply, KeepAwakeReply(state: .ended(at: t0 + 60, reason: .cancelled), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read"])
        XCTAssertEqual(fake.with { $0.flag }, .cleared)
    }

    /// Unchanged by F2: a re-arm pmset refuses over the helper's own set flag rolls back to the
    /// old mode and sets the flag for it again.
    func testAFailedReArmOverItsOwnFlagRollsBackAndSetsItAgain() async {
        let fake = FakeKeepAwakeMachine()
        let service = await started(fake)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.failSetsRemaining = 1 }
        let reply = await service.arm(seconds: 1_800, floorEnabled: false, now: t0 + 60)
        XCTAssertEqual(reply, KeepAwakeReply(state: .armed(deadline: t0 + 7_200, floorEnabled: true), failure: .commandFailed(command: "pmset", status: 1), thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["set 1", "set 1", "read"])
        XCTAssertEqual(fake.with { $0.flag }, .set)
        XCTAssertEqual(stateFile.load(), .armed(deadline: t0 + 7_200, floorEnabled: true))
    }
}
