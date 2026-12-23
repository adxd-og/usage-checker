import Foundation

/// One way to write a length of time (spec 2026-12-23 UX pass § U5, S31): "2h 5m", "2h", "45m",
/// "1d 2h"; aloud "2 hours 5 minutes"; and one "ago": "5s ago", "12m ago", "3d ago".
///
/// Two units at most unless a surface asks otherwise, a unit with nothing in it left out, rounded
/// down, days from twenty-four hours. In `CLICore/` because the app, the CLI and the widget print
/// durations; the widget compiles this file by path. A length no integer holds is bounded, never
/// converted: a date from a file or a server must not stop the app.
enum DurationCopy {
    static let justNow = "just now"

    /// "2h 5m", "2h", "45m", "1d 2h". Something left is never "0m"; nothing left is.
    static func compact(_ seconds: TimeInterval, units: Int = 2) -> String {
        let length = bounded(seconds)
        guard length > 0 else { return "0m" }
        let parts = counted(length, units: units)
        guard !parts.isEmpty else { return "1m" }
        return parts.map { "\($0.count)\($0.unit.letter)" }.joined(separator: " ")
    }

    /// "40s", "47m", "2h", "3d": one unit, seconds below a minute, never "0s".
    static func single(_ seconds: TimeInterval) -> String {
        let length = bounded(seconds)
        return length < 60 ? "\(max(1, Int(length)))s" : compact(length, units: 1)
    }

    /// "just now" under five seconds, then `single` and "ago". A clock that runs behind the date
    /// counts as no age at all.
    static func ago(_ date: Date, now: Date) -> String {
        let age = now.timeIntervalSince(date)
        return age >= 5 ? "\(single(age)) ago" : justNow
    }

    /// "2 hours 5 minutes", for VoiceOver, which reads "2h 5m" as letters.
    static func spoken(_ seconds: TimeInterval, units: Int = 2) -> String {
        let parts = counted(bounded(seconds), units: units)
        guard !parts.isEmpty else { return "less than a minute" }
        return parts
            .map { "\($0.count) \($0.unit.word)\($0.count == 1 ? "" : "s")" }
            .joined(separator: " ")
    }

    /// The units, largest first, by the minutes in each.
    private enum Unit: Int, CaseIterable {
        case day = 1_440
        case hour = 60
        case minute = 1

        var letter: String {
            switch self {
            case .day: return "d"
            case .hour: return "h"
            case .minute: return "m"
            }
        }

        var word: String {
            switch self {
            case .day: return "day"
            case .hour: return "hour"
            case .minute: return "minute"
            }
        }
    }

    /// The largest unit with something in it and the ones next to it, `units` in all, without
    /// the empty ones.
    private static func counted(_ seconds: TimeInterval, units: Int) -> [(count: Int, unit: Unit)] {
        var minutes = Int(seconds / 60)
        var all: [(count: Int, unit: Unit)] = []
        for unit in Unit.allCases {
            all.append((count: minutes / unit.rawValue, unit: unit))
            minutes %= unit.rawValue
        }
        return all.drop(while: { $0.count == 0 }).prefix(units).filter { $0.count > 0 }
    }

    /// Thirty thousand years: past any date the app reads, far below what an `Int` holds.
    private static let longest: TimeInterval = 1_000_000_000_000

    private static func bounded(_ seconds: TimeInterval) -> TimeInterval {
        guard !seconds.isNaN else { return 0 }
        return min(max(seconds, 0), longest)
    }
}
