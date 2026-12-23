import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure, § P2, K8: "the time elapsed since the arm ... has reached the
/// armed duration". The elapsed time is counted from the Apply, on the reading taken with that
/// Apply, not from whatever the helper read last: a helper may have been up for hours before it
/// is armed, or armed again.
final class KeepAwakeSteadyClockVerificationTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeepAwakeSteadyClockVerificationTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testTheCountStartsAtEachApplyNotAtTheHelpersLastReading() async {
        let fake = FakeKeepAwakeMachine()
        fake.with { $0.steady = 1_000 }
        let service = KeepAwakeService(
            machine: fake.machine(),
            stateFile: KeepAwakeStateFile(url: directory.appendingPathComponent("keepawake.json"))
        )
        _ = await service.start(now: t0)

        // Ten hours later, nothing armed in between: two hours from here.
        fake.with { $0.steady = 37_000 }
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0 + 36_000)
        fake.with { $0.steady = 37_060 }
        let first = await service.tick(now: t0 + 36_060)
        XCTAssertEqual(first.state, .armed(deadline: t0 + 43_200, floorEnabled: true))

        // Apply again an hour in: two hours from the second Apply, whatever the wall clock does.
        fake.with { $0.steady = 40_600 }
        _ = await service.arm(seconds: 7_200, floorEnabled: true, now: t0 + 39_600)
        fake.with { $0.steady = 47_799 }
        let almost = await service.tick(now: t0)
        XCTAssertEqual(almost.state, .armed(deadline: t0 + 46_800, floorEnabled: true), "a second short")
        fake.with { $0.steady = 47_800 }
        let over = await service.tick(now: t0 + 1)
        XCTAssertEqual(over.state, .ended(at: t0 + 46_800, reason: .deadline))
    }
}
