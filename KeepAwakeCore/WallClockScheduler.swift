import Foundation

/// A one-shot timer for a moment on the wall clock, which goes on through sleep. `onFire` is set
/// once, before the first `schedule`.
///
/// With `uptimeToo` a second timer runs for the same delay on uptime (backlog closure spec
/// 2026-12-23, P2 A4): a clock set back moves the wall time away and leaves this one where it was.
/// The first to fire cancels the other. The tick has both, because a tick that comes early only
/// reads and asks for the next; the idle exit has the wall time alone, because it re-checks that
/// time and asks for no other.
final class WallClockScheduler: @unchecked Sendable {
    private let queue: DispatchQueue
    private let uptimeToo: Bool
    /// The wall clock the uptime delay is measured by.
    private let now: @Sendable () -> Date
    /// The pending timers, on `queue` only: none, the wall one, or both.
    private var timers: [DispatchSourceTimer] = []
    var onFire: (@Sendable () -> Void)?

    init(label: String, uptimeToo: Bool = false, now: @escaping @Sendable () -> Date = { Date() }) {
        queue = DispatchQueue(label: label)
        self.uptimeToo = uptimeToo
        self.now = now
    }

    /// Replaces what is pending; nil cancels it.
    func schedule(_ date: Date?) {
        queue.async {
            self.cancelTimers()
            guard let date else { return }
            self.start { $0.schedule(wallDeadline: Self.wallTime(date)) }
            if self.uptimeToo {
                let delay = KeepAwakeRules.tickDelay(until: date, now: self.now())
                self.start { $0.schedule(deadline: .now() + delay) }
            }
        }
    }

    private func start(_ set: (DispatchSourceTimer) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        set(timer)
        timer.setEventHandler { [weak self] in self?.fire() }
        timer.resume()
        timers.append(timer)
    }

    /// On `queue`. A timer cancelled here runs its handler no more, even when it was due at the
    /// same moment: handlers and `cancel` share the serial queue.
    private func fire() {
        cancelTimers()
        onFire?()
    }

    private func cancelTimers() {
        for timer in timers { timer.cancel() }
        timers = []
    }

    private static func wallTime(_ date: Date) -> DispatchWallTime {
        let t = date.timeIntervalSince1970
        let seconds = t.rounded(.down)
        return DispatchWallTime(timespec: timespec(tv_sec: Int(seconds), tv_nsec: Int((t - seconds) * 1_000_000_000)))
    }
}
