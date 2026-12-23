import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure, § P2, K4: "A test drives each of the five calls over the real
/// service and the fake machine and decodes the reply." What the builder's one script leaves open:
/// both values of each switch, and that the app's poll through the handler is the service's poll
/// (`state`), which leaves the pending tick to the timer (thermal guard spec 2026-11-19, § Plan
/// decisions 2a), and not its tick.
final class KeepAwakeXPCHandlerVerificationTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeepAwakeXPCHandlerVerificationTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var moment: Date
        init(_ moment: Date) { self.moment = moment }
        func set(_ moment: Date) { lock.withLock { self.moment = moment } }
        func now() -> Date { lock.withLock { moment } }
    }

    private func reply(_ call: (@escaping @Sendable (Data) -> Void) -> Void) async throws -> KeepAwakeReply {
        let data: Data = await withCheckedContinuation { continuation in
            call { continuation.resume(returning: $0) }
        }
        return try XCTUnwrap(KeepAwakeCoding.decode(KeepAwakeReply.self, from: data))
    }

    private func handler(_ fake: FakeKeepAwakeMachine, _ clock: Clock) async -> any KeepAwakeXPCProtocol {
        let service = KeepAwakeService(
            machine: fake.machine(),
            stateFile: KeepAwakeStateFile(url: directory.appendingPathComponent("keepawake.json"))
        )
        _ = await service.start(now: t0)
        return KeepAwakeXPCHandler(service: service, now: { clock.now() })
    }

    func testEachSwitchCarriesTheCallersValueBothWays() async throws {
        let fake = FakeKeepAwakeMachine()
        let clock = Clock(t0)
        let handler = await handler(fake, clock)

        let armed = try await reply { handler.arm(seconds: 3_600, floorEnabled: true, withReply: $0) }
        XCTAssertEqual(armed.state, .armed(deadline: t0 + 3_600, floorEnabled: true))

        let floorOff = try await reply { handler.setFloor(enabled: false, withReply: $0) }
        XCTAssertEqual(floorOff.state, .armed(deadline: t0 + 3_600, floorEnabled: false))

        let guardOff = try await reply { handler.setThermalGuard(enabled: false, withReply: $0) }
        XCTAssertEqual(guardOff.thermalGuard, false)

        let guardOn = try await reply { handler.setThermalGuard(enabled: true, withReply: $0) }
        XCTAssertEqual(guardOn.thermalGuard, true)
        XCTAssertEqual(guardOn.state, .armed(deadline: t0 + 3_600, floorEnabled: false))
    }

    /// The app asks `state` on every poll. Forty-five seconds into a minute the pending tick is
    /// still the one asked for at Apply.
    func testTheAppsPollThroughTheHandlerDoesNotMoveThePendingTick() async throws {
        let fake = FakeKeepAwakeMachine()
        let clock = Clock(t0)
        let handler = await handler(fake, clock)
        _ = try await reply { handler.arm(seconds: 3_600, floorEnabled: true, withReply: $0) }
        fake.with { $0.scheduled = [] }

        clock.set(t0 + 45)
        _ = try await reply { handler.state(withReply: $0) }

        XCTAssertEqual(fake.with { $0.scheduled }, [t0 + 60])
    }
}
