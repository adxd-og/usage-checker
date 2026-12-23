import Foundation

/// A one-shot wall-clock timer: the deadline holds across clock changes and sleep. `onFire`
/// is set once, before the first `schedule`.
final class WallClockScheduler: @unchecked Sendable {
    private let queue: DispatchQueue
    private var timer: DispatchSourceTimer?
    var onFire: (@Sendable () -> Void)?

    init(label: String) {
        queue = DispatchQueue(label: label)
    }

    /// Replaces the pending timer; nil cancels it.
    func schedule(_ date: Date?) {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            guard let date else { return }
            let t = date.timeIntervalSince1970
            let seconds = t.rounded(.down)
            let deadline = DispatchWallTime(timespec: timespec(tv_sec: Int(seconds), tv_nsec: Int((t - seconds) * 1_000_000_000)))
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(wallDeadline: deadline)
            let onFire = self.onFire
            timer.setEventHandler { onFire?() }
            timer.resume()
            self.timer = timer
        }
    }
}
