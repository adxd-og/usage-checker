import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure, § P2, K4: the object the helper exports over XPC, driven
/// through the protocol, over the real service and the fake machine. Each call must reach its own
/// method of the service, with the caller's arguments and the handler's clock, and come back as
/// that reply's JSON: two swapped bodies fail here.
final class KeepAwakeXPCHandlerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeepAwakeXPCHandlerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The clock the handler stamps its calls with, moved by the test.
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var moment: Date
        init(_ moment: Date) { self.moment = moment }
        func set(_ moment: Date) { lock.withLock { self.moment = moment } }
        func now() -> Date { lock.withLock { moment } }
    }

    /// One XPC call, answered: the JSON it replied with, decoded as the app decodes it.
    private func reply(_ call: (@escaping @Sendable (Data) -> Void) -> Void) async throws -> KeepAwakeReply {
        let data: Data = await withCheckedContinuation { continuation in
            call { continuation.resume(returning: $0) }
        }
        return try XCTUnwrap(KeepAwakeCoding.decode(KeepAwakeReply.self, from: data))
    }

    func testEachCallReachesItsOwnMethodAndComesBackAsItsReply() async throws {
        let fake = FakeKeepAwakeMachine()
        let service = KeepAwakeService(
            machine: fake.machine(),
            stateFile: KeepAwakeStateFile(url: directory.appendingPathComponent("keepawake.json"))
        )
        _ = await service.start(now: t0)
        fake.with { $0.calls = [] }
        let clock = Clock(t0)
        let handler: any KeepAwakeXPCProtocol = KeepAwakeXPCHandler(service: service, now: { clock.now() })

        let armed = try await reply { handler.arm(seconds: 7_200, floorEnabled: false, withReply: $0) }
        XCTAssertEqual(
            armed,
            KeepAwakeReply(state: .armed(deadline: t0 + 7_200, floorEnabled: false), failure: nil, thermal: .nominal, thermalGuard: true)
        )
        XCTAssertEqual(fake.with { $0.calls }, ["set 1", "read"])

        clock.set(t0 + 60)
        let floorOn = try await reply { handler.setFloor(enabled: true, withReply: $0) }
        XCTAssertEqual(
            floorOn,
            KeepAwakeReply(state: .armed(deadline: t0 + 7_200, floorEnabled: true), failure: nil, thermal: .nominal, thermalGuard: true)
        )

        let guardOff = try await reply { handler.setThermalGuard(enabled: false, withReply: $0) }
        XCTAssertEqual(
            guardOff,
            KeepAwakeReply(state: .armed(deadline: t0 + 7_200, floorEnabled: true), failure: nil, thermal: .nominal, thermalGuard: false)
        )

        let polled = try await reply { handler.state(withReply: $0) }
        XCTAssertEqual(polled, guardOff, "a poll changes nothing")
        XCTAssertEqual(fake.with { $0.calls }, ["set 1", "read"], "only Apply and Cancel touch the flag")

        clock.set(t0 + 120)
        let cancelled = try await reply { handler.disarm(withReply: $0) }
        XCTAssertEqual(
            cancelled,
            KeepAwakeReply(state: .ended(at: t0 + 120, reason: .cancelled), failure: nil, thermal: .nominal, thermalGuard: false)
        )
        XCTAssertEqual(fake.with { $0.calls }, ["set 1", "read", "set 0", "read"])
    }
}
