import Foundation

/// The two times every line of a widget is measured between.
struct WidgetMoment: Equatable, Sendable {
    /// When the app last wrote the file (`WidgetSnapshot.ageFrom`).
    let updatedAt: Date
    /// The timeline entry's date, never `Date()`: WidgetKit renders the entries ahead of time,
    /// so a view that asks the clock prints one age on all of them.
    let now: Date
}

enum WidgetTime {
    static func ago(_ date: Date, now: Date) -> String {
        let delta = max(0, now.timeIntervalSince(date))
        if delta < 5 { return "just now" }
        if delta < 60 { return "\(Int(delta)) sec ago" }
        if delta < 3600 { return "\(Int(delta / 60)) min ago" }
        if delta < 24 * 3600 { return "\(Int(delta / 3600))h ago" }
        return "\(Int(delta / (24 * 3600)))d ago"
    }

    static func until(_ date: Date, now: Date) -> String {
        let delta = date.timeIntervalSince(now)
        if delta <= 0 { return "now" }
        if delta < 3600 { return "in \(Int(delta / 60))m" }
        if delta < 24 * 3600 { return "in \(Int(delta / 3600))h" }
        return "in \(Int(delta / (24 * 3600)))d"
    }
}

/// The widget's words about time. In a file the app compiles too, as `WidgetEntryRules` is.
enum WidgetCopy {
    static func updated(_ moment: WidgetMoment) -> String {
        "Updated \(WidgetTime.ago(moment.updatedAt, now: moment.now))"
    }
}
