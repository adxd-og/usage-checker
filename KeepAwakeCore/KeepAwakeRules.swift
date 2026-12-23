// KeepAwakeCore: the keep-awake feature's rules, state, engine, readings and XPC contract.
// Compiled into both the app (so its test bundle covers it) and the omelette-keepawake daemon.
import Foundation

/// The internal battery as the floor sees it: whether it is the power source, and its charge.
struct KeepAwakePower: Equatable, Sendable {
    var onBattery: Bool
    var percent: Int
}

/// Keep awake with the lid closed (spec 2026-10-26, § Design › Behaviour): timed only, from
/// one minute to 7 d 23 h 59 min (more is brought down to it on Apply), and ended by
/// itself on battery below 25 %.
enum KeepAwakeRules {
    static let minimumDuration: TimeInterval = 60
    static let maximumDuration: TimeInterval = 691_140
    static let maximumDays = 7
    static let batteryFloorPercent = 25
    /// How often the daemon looks at the deadline and the battery while armed.
    static let tickInterval: TimeInterval = 60

    /// The popover's three number fields.
    struct Parts: Equatable, Sendable {
        var days: Int
        var hours: Int
        var minutes: Int
    }

    /// 7 d 23 h 59 min: the fields' ceiling (owner, 2026-10-27).
    private static let maximumMinutes = 11_519

    /// The fields' total in seconds. A negative field or a zero total is refused (nil); a
    /// total over the ceiling is brought down to it (owner, 2026-10-27: Apply adapts, the
    /// block only says so). Checked before multiplying, so an absurd value cannot overflow.
    static func duration(days: Int, hours: Int, minutes: Int) -> TimeInterval? {
        guard days >= 0, hours >= 0, minutes >= 0 else { return nil }
        guard days <= maximumDays, hours <= maximumMinutes / 60, minutes <= maximumMinutes else {
            return maximumDuration
        }
        let totalMinutes = days * 1_440 + hours * 60 + minutes
        guard totalMinutes >= 1 else { return nil }
        return TimeInterval(min(totalMinutes, maximumMinutes) * 60)
    }

    /// The privileged side's check: it refuses anything outside one minute to 7 d 23 h 59 min
    /// rather than capping it (plan D4).
    static func accepts(duration: TimeInterval) -> Bool {
        duration.isFinite && duration >= minimumDuration && duration <= maximumDuration
    }

    /// A remembered duration back into the three fields, brought inside 1 minute … 7 d 23 h 59 min.
    static func parts(totalMinutes: Int) -> Parts {
        let total = min(max(totalMinutes, 1), maximumMinutes)
        return Parts(days: total / 1_440, hours: (total % 1_440) / 60, minutes: total % 60)
    }

    /// On battery and below the floor; on the charger the battery never ends the mode.
    static func isBelowFloor(_ power: KeepAwakePower) -> Bool {
        power.onBattery && power.percent < batteryFloorPercent
    }
}

extension KeepAwakeRules {
    /// The app's local countdown (spec § Behaviour › Visible): an armed state past its deadline
    /// reads as ended by the deadline, at the deadline, even before the helper says so.
    static func effectiveState(_ state: KeepAwakeState, now: Date) -> KeepAwakeState {
        if case .armed(let deadline, _) = state, now >= deadline {
            return .ended(at: deadline, reason: .deadline)
        }
        return state
    }

    /// Armed and before its deadline.
    static func isActive(_ state: KeepAwakeState, now: Date) -> Bool {
        effectiveState(state, now: now).isArmed
    }
}

extension KeepAwakeRules {
    /// The thermal guard (spec 2026-11-19, § Rule): with the lid closed and the guard on, this
    /// level ends an armed mode at the first reading that sees it. The helper reads on its minute
    /// tick and on a thermal change, not when the lid closes, so that is within a minute of the
    /// lid closing (spec § Plan decisions accepted by the session, item 2). The name is the
    /// spec's ("at once"). The owner's spike may move the level; nothing else changes then.
    static let heatEndsAtOnce: KeepAwakeThermalLevel = .critical
    /// This level ends it once it has held for `heatHoldInterval`.
    static let heatEndsWhenHeld: KeepAwakeThermalLevel = .serious
    /// "Two readings in a row, a minute apart": how long `heatEndsWhenHeld` must hold.
    static let heatHoldInterval: TimeInterval = 60

    /// Where the hot run this reading belongs to began: `previous` while the run goes on, `now`
    /// when this reading starts it (or when `previous` lies after `now`: a clock set back starts
    /// the run again rather than stretching it), nil when this reading breaks it — cooler than
    /// `heatEndsWhenHeld`, the lid open, or the guard off. Heat with the lid open counts nothing:
    /// an open Mac under load is ordinary use. Readings come from the minute tick and from the
    /// change notification, so the minute is counted from the run's first reading, not from the
    /// reading before.
    static func hotSince(level: KeepAwakeThermalLevel, previous: Date?, now: Date, lidClosed: Bool, guardEnabled: Bool) -> Date? {
        guard lidClosed, guardEnabled, level >= heatEndsWhenHeld else { return nil }
        guard let previous, previous <= now else { return now }
        return previous
    }

    /// Whether this reading ends the mode for heat: with the lid closed and the guard on,
    /// `heatEndsAtOnce` at this reading, and `heatEndsWhenHeld` once the run that began at
    /// `hotSince` has lasted `heatHoldInterval` (so within two minutes of the lid closing). One
    /// hot reading that cools within the minute ends nothing: the run it began is gone
    /// (`hotSince`).
    static func endsForHeat(level: KeepAwakeThermalLevel, hotSince: Date?, now: Date, lidClosed: Bool, guardEnabled: Bool) -> Bool {
        guard lidClosed, guardEnabled else { return false }
        if level >= heatEndsAtOnce { return true }
        guard level >= heatEndsWhenHeld, let hotSince else { return false }
        return now.timeIntervalSince(hotSince) >= heatHoldInterval
    }
}

extension KeepAwakeRules {
    /// How long the tick's uptime timer runs for a tick wanted at `date` (backlog closure spec
    /// 2026-12-23, P2 A4): what the wall clock says is left, never negative and never more than
    /// `tickInterval`, since no tick is ever wanted later than that. So a clock set back between
    /// the service's decision and this reading does not stretch the delay.
    static func tickDelay(until date: Date, now: Date) -> TimeInterval {
        min(max(0, date.timeIntervalSince(now)), tickInterval)
    }
}

extension KeepAwakeRules {
    /// The time left until a deadline as the app may count with it (backlog closure spec
    /// 2026-12-23, P2 K3): never below nothing, never above the longest mode there is. A reply is
    /// decoded, not trusted, and a number no integer holds would stop the app where it is
    /// converted. Something that is no number is no time left.
    static func timeLeft(_ seconds: TimeInterval) -> TimeInterval {
        guard seconds > 0 else { return 0 }
        return min(seconds, maximumDuration)
    }
}
