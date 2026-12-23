import Foundation

/// Which moments a line of a local log can name. A damaged line can say anything, and a figure
/// dated outside real time would put a day in a far year into History.
/// Spec: docs/superpowers/specs/2026-12-23-backlog-closure.md § P9.
enum LogTimeRules {
    /// How far past now a line's time can be: a day, for a clock that was set wrong.
    static let furthestAhead: TimeInterval = 24 * 3600

    /// Whether a line can have been written then: from 2000-01-01 to a day after `now`, both
    /// included. Asked before a calendar or a whole number sees `moment`: neither holds them all.
    nonisolated static func isRealTime(_ moment: Date, now: Date) -> Bool {
        moment >= ServerReadingRules.earliestDate && moment <= now.addingTimeInterval(furthestAhead)
    }
}
