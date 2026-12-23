import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure, § P2, K2: "the last good reading stands" — for as long as the
/// registry does not answer, not for one failed read.
final class KeepAwakeUnreadLidVerificationTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeepAwakeUnreadLidVerificationTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A hot minute counted from a closed-lid reading goes on through two failed readings and ends
    /// the mode when the registry answers again.
    func testAHotRunGoesOnThroughTwoFailedReadingsAndTheRecovery() async {
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.lid = KeepAwakeLid(closed: true, causesSleep: true) }
        let service = KeepAwakeService(
            machine: fake.machine(),
            stateFile: KeepAwakeStateFile(url: directory.appendingPathComponent("keepawake.json"))
        )
        _ = await service.start(now: t0)
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0)
        fake.with { $0.calls = []; $0.thermal = .serious }

        let begun = await service.tick(now: t0 + 60)
        XCTAssertTrue(begun.state.isArmed, "the hot minute starts here")
        fake.with { $0.lidReadable = false }
        let once = await service.thermalChanged(now: t0 + 75)
        XCTAssertTrue(once.state.isArmed)
        let twice = await service.thermalChanged(now: t0 + 90)
        XCTAssertTrue(twice.state.isArmed)
        fake.with { $0.lidReadable = true }
        let again = await service.tick(now: t0 + 120)

        XCTAssertEqual(again.state, .ended(at: t0 + 120, reason: .overheated))
        XCTAssertEqual(fake.with { $0.calls }, ["set 0", "read", "sleepnow"])
    }
}
