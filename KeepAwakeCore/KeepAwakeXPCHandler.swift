import Foundation

/// The exported object: each call hops onto the service's actor and replies with its JSON.
/// Captures the service and the clock, never `self` (an `NSObject` is not Sendable). It lives in
/// the shared core so the app's tests build it (backlog closure spec 2026-12-23, P2 K4); only the
/// daemon's listener exports one, with the real clock.
final class KeepAwakeXPCHandler: NSObject, KeepAwakeXPCProtocol {
    let service: KeepAwakeService
    /// Read when a call's task runs, as the moment the input happened.
    let now: @Sendable () -> Date

    init(service: KeepAwakeService, now: @escaping @Sendable () -> Date = { Date() }) {
        self.service = service
        self.now = now
    }

    func arm(seconds: Double, floorEnabled: Bool, withReply reply: @escaping @Sendable (Data) -> Void) {
        let service = self.service
        let now = self.now
        Task {
            let result = await service.arm(seconds: seconds, floorEnabled: floorEnabled, now: now())
            reply(KeepAwakeCoding.encode(result))
        }
    }

    func disarm(withReply reply: @escaping @Sendable (Data) -> Void) {
        let service = self.service
        let now = self.now
        Task {
            let result = await service.disarm(now: now())
            reply(KeepAwakeCoding.encode(result))
        }
    }

    func setFloor(enabled: Bool, withReply reply: @escaping @Sendable (Data) -> Void) {
        let service = self.service
        let now = self.now
        Task {
            let result = await service.setFloor(enabled: enabled, now: now())
            reply(KeepAwakeCoding.encode(result))
        }
    }

    func setThermalGuard(enabled: Bool, withReply reply: @escaping @Sendable (Data) -> Void) {
        let service = self.service
        let now = self.now
        Task {
            let result = await service.setThermalGuard(enabled: enabled, now: now())
            reply(KeepAwakeCoding.encode(result))
        }
    }

    func state(withReply reply: @escaping @Sendable (Data) -> Void) {
        let service = self.service
        let now = self.now
        Task {
            let result = await service.state(now: now())
            reply(KeepAwakeCoding.encode(result))
        }
    }
}
