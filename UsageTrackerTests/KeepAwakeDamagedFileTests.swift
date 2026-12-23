import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure, § P2, K1: "One bad field does not lose the claim on the flag."
/// What the helper reads from a state file with one part damaged, and what its next start does.
final class KeepAwakeDamagedFileTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)
    private let closedLid = KeepAwakeLid(closed: true, causesSleep: true)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeepAwakeDamagedFileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var stateFile: KeepAwakeStateFile {
        KeepAwakeStateFile(url: directory.appendingPathComponent("keepawake.json"))
    }

    private func write(_ text: String) throws {
        try Data(text.utf8).write(to: stateFile.url)
    }

    // MARK: - What the file says

    func testAFieldThatCannotBeReadIsAbsentAndTheRestStays() throws {
        let state = #""state":{"armed":{"deadline":1793007200,"floorEnabled":true}},"version":1"#
        let armed = KeepAwakeState.armed(deadline: t0 + 7_200, floorEnabled: true)
        for bad in [#"{"melted":{}}"#, #"{"readBack":{}}"#, "7", #""readBack""#, "[]", "null"] {
            try write(#"{"failure":\#(bad),"ownsFlag":true,"sleepOwed":true,\#(state)}"#)
            XCTAssertEqual(stateFile.load(), armed, bad)
            XCTAssertNil(stateFile.loadFailure(), bad)
            XCTAssertTrue(stateFile.loadOwnsFlag(), bad)
            XCTAssertTrue(stateFile.loadSleepOwed(), bad)
        }
        for bad in [#""yes""#, "1", "[]", "{}", "null"] {
            try write(#"{"failure":{"readBack":{"expected":false}},"ownsFlag":true,"sleepOwed":\#(bad),\#(state)}"#)
            XCTAssertEqual(stateFile.load(), armed, bad)
            XCTAssertEqual(stateFile.loadFailure(), .readBack(expected: false), bad)
            XCTAssertTrue(stateFile.loadOwnsFlag(), bad)
            XCTAssertFalse(stateFile.loadSleepOwed(), bad)

            try write(#"{"failure":{"readBack":{"expected":false}},"ownsFlag":\#(bad),"sleepOwed":true,\#(state)}"#)
            XCTAssertEqual(stateFile.load(), armed, bad)
            XCTAssertEqual(stateFile.loadFailure(), .readBack(expected: false), bad)
            XCTAssertFalse(stateFile.loadOwnsFlag(), bad)
            XCTAssertTrue(stateFile.loadSleepOwed(), bad)
        }
    }

    func testAStateThatCannotBeReadIsNoneAndTheClaimsBesideItStay() throws {
        let damaged = [
            #""state":{"paused":{}},"#, #""state":{"ended":{"at":"soon"}},"#, #""state":{},"#,
            #""state":5,"#, #""state":"armed","#, #""state":null,"#, "",
        ]
        for state in damaged {
            try write(#"{"ownsFlag":true,"sleepOwed":true,\#(state)"version":1}"#)
            XCTAssertNil(stateFile.load(), state)
            XCTAssertFalse(stateFile.loadArmedClaim(), state)
            XCTAssertTrue(stateFile.loadOwnsFlag(), state)
            XCTAssertTrue(stateFile.loadSleepOwed(), state)
        }
    }

    func testAnArmedStateThatCannotBeReadIsStillAClaim() throws {
        let damaged = [
            #"{"armed":{"deadline":1793007200}}"#,
            #"{"armed":{"deadline":"later","floorEnabled":true}}"#,
            #"{"armed":{}}"#, #"{"armed":5}"#, #"{"armed":null}"#,
            #"{"armed":{"deadline":1793007200,"floorEnabled":true},"idle":{}}"#,
        ]
        for state in damaged {
            try write(#"{"state":\#(state),"version":1}"#)
            XCTAssertNil(stateFile.load(), state)
            XCTAssertTrue(stateFile.loadArmedClaim(), state)
        }
        // A state that reads speaks for itself, and a file that does not read claims nothing.
        try stateFile.save(.armed(deadline: t0 + 7_200, floorEnabled: true))
        XCTAssertFalse(stateFile.loadArmedClaim())
        try stateFile.save(.idle)
        XCTAssertFalse(stateFile.loadArmedClaim())
        try write("not json")
        XCTAssertFalse(stateFile.loadArmedClaim())
        try write(#"[{"state":{"armed":{}}}]"#)
        XCTAssertFalse(stateFile.loadArmedClaim())
    }

    func testAVersionThatIsMissingOrNotANumberReadsAsOne() throws {
        for version in ["", #","version":null"#, #","version":"2""#, #","version":true"#, #","version":[2]"#, #","version":1.0"#] {
            try write(#"{"ownsFlag":true,"state":{"ended":{"at":1793000000,"reason":"cancelled"}}\#(version)}"#)
            XCTAssertEqual(stateFile.load(), .ended(at: t0, reason: .cancelled), version)
            XCTAssertTrue(stateFile.loadOwnsFlag(), version)
        }
    }

    func testAnotherVersionNumberStillReadsAsNothing() throws {
        for version in ["2", "0", "-1", "1.5", "1e300"] {
            try write(#"{"ownsFlag":true,"sleepOwed":true,"state":{"armed":{}},"version":\#(version)}"#)
            XCTAssertNil(stateFile.load(), version)
            XCTAssertFalse(stateFile.loadOwnsFlag(), version)
            XCTAssertFalse(stateFile.loadSleepOwed(), version)
            XCTAssertFalse(stateFile.loadArmedClaim(), version)
        }
    }

    // MARK: - What the next start does

    /// The helper died while armed and the file's deadline is damaged. The flag is on, the lid is
    /// closed: the start clears it, sleeps, and reports a restart, as for a file that reads.
    func testAStartOverADamagedArmedFileClearsTheFlagAndReportsARestart() async throws {
        try write(#"{"state":{"armed":{"deadline":"later","floorEnabled":true}},"version":1}"#)
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .set; $0.lid = closedLid }
        let reply = await KeepAwakeService(machine: fake.machine(), stateFile: stateFile).start(now: t0)
        XCTAssertEqual(reply, KeepAwakeReply(state: .ended(at: t0, reason: .restarted), failure: nil, thermal: .nominal, thermalGuard: true))
        XCTAssertEqual(fake.with { $0.calls }, ["read", "set 0", "read", "sleepnow"])
        XCTAssertEqual(fake.with { $0.flag }, .cleared)
        XCTAssertEqual(stateFile.load(), .ended(at: t0, reason: .restarted))
        XCTAssertFalse(stateFile.loadOwnsFlag())
    }

    func testADamagedArmedFileIsARestartWhenTheFlagAlreadyReadsClear() async throws {
        try write(#"{"state":{"armed":{}},"version":1}"#)
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .cleared; $0.lid = closedLid }
        let reply = await KeepAwakeService(machine: fake.machine(), stateFile: stateFile).start(now: t0)
        XCTAssertEqual(reply.state, .ended(at: t0, reason: .restarted))
        XCTAssertEqual(fake.with { $0.calls }, ["read", "set 0", "read"], "nothing held the Mac awake: no sleep")
    }

    func testAStartOverAnUnknownStateWithTheClaimClearsTheFlag() async throws {
        try write(#"{"ownsFlag":true,"state":{"paused":{}},"version":1}"#)
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .set }
        let reply = await KeepAwakeService(machine: fake.machine(), stateFile: stateFile).start(now: t0)
        XCTAssertEqual(reply.state, .ended(at: t0, reason: .restarted))
        XCTAssertEqual(fake.with { $0.calls }, ["read", "set 0", "read"])
    }

    /// Nothing in the file says the flag is the helper's: it may be another tool's (rule 11).
    func testAStartOverADamagedEndWithoutAClaimLeavesTheFlagAlone() async throws {
        try write(#"{"state":{"ended":{"at":"soon","reason":"deadline"}},"version":1}"#)
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.flag = .set; $0.lid = closedLid }
        let reply = await KeepAwakeService(machine: fake.machine(), stateFile: stateFile).start(now: t0)
        XCTAssertEqual(reply.state, .idle)
        XCTAssertEqual(fake.with { $0.calls }, ["read"])
        XCTAssertEqual(fake.with { $0.flag }, .set)
    }
}
