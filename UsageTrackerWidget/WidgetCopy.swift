import Foundation

/// The two times every line of a widget is measured between.
struct WidgetMoment: Equatable, Sendable {
    /// When the app last wrote the file (`WidgetSnapshot.ageFrom`).
    let updatedAt: Date
    /// The timeline entry's date, never `Date()`: WidgetKit renders the entries ahead of time,
    /// so a view that asks the clock prints one age on all of them.
    let now: Date

    /// The age from which a number is last known and not current: an hour, the widget's own bound
    /// and not the CLI's ten minutes (`StatusSnapshot.freshness`). `brioche status` reads the
    /// app's file when it is asked; a placed widget reads its own when WidgetKit reloads it, every
    /// 15 to 60 minutes for an app that is never in the foreground. Ten minutes would dim it about
    /// half the time while Brioche polls.
    static let oldAfter: TimeInterval = 3600

    /// Whether a date still passes for current at this entry. Half-open: exactly an hour is old.
    func isRecent(_ date: Date) -> Bool { now.timeIntervalSince(date) < Self.oldAfter }

    /// Brioche has not written the file for that long: it quit, or the Mac slept or was locked.
    /// Judged by the write and not by the newest number in the file, which is a day old beside a
    /// closed provider while the app goes on writing. Every number in it is then last known.
    var isOld: Bool { !isRecent(updatedAt) }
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

    /// The countdown to a moment still ahead. A reset that has passed is `WidgetCopy.reset`'s.
    static func until(_ date: Date, now: Date) -> String {
        let delta = max(0, date.timeIntervalSince(now))
        if delta < 3600 { return "in \(Int(delta / 60))m" }
        if delta < 24 * 3600 { return "in \(Int(delta / 3600))h" }
        return "in \(Int(delta / (24 * 3600)))d"
    }
}

/// What stands at the end of a widget's row, in three lengths: the view draws the longest that
/// fits beside the row's name and figure. A row never wraps and never sets smaller text.
struct WidgetNote: Equatable, Sendable {
    let full: String
    let short: String
    let shortest: String

    init(full: String, short: String, shortest: String) {
        self.full = full
        self.short = short
        self.shortest = shortest
    }

    /// A note with nothing to drop, like a countdown.
    init(_ text: String) {
        self.init(full: text, short: text, shortest: text)
    }
}

/// The widget's words about time. In a file the app compiles too, as `WidgetEntryRules` is.
enum WidgetCopy {
    static func updated(_ moment: WidgetMoment) -> String {
        "Updated \(WidgetTime.ago(moment.updatedAt, now: moment.now))"
    }

    /// "reset 13:00", with its day once that is another: a window that has started over since its
    /// number was read. A bare now would pass the number from before for a current one, and 0 % is
    /// a figure nobody has read.
    static func reset(
        at date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        "reset \(RelativeStamp.asOf(date, now: now, calendar: calendar, locale: locale))"
    }

    /// "Last known 14:05 · Not running", in `RetainedCopy`'s title and stamp and the app's word
    /// for the state. Where that does not fit, the title goes first and the word second: the
    /// date is what makes an old number honest. No date (a file 4.4.0 wrote) is "Last known".
    static func lastKnown(
        at stamp: Date?, state: String?, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> WidgetNote {
        func joined(_ parts: [String?], by separator: String) -> String {
            parts.compactMap { $0 }.joined(separator: separator)
        }
        let date = stamp.map { RelativeStamp.asOf($0, now: now, calendar: calendar, locale: locale) }
        let titled = joined([RetainedCopy.lastKnownTitle, date], by: " ")
        return WidgetNote(
            full: joined([titled, state], by: " · "),
            short: date.map { joined([$0, state], by: " · ") } ?? titled,
            shortest: date ?? titled
        )
    }
}
