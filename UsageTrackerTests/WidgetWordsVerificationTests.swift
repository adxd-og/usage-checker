import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U4: relative times move with the timeline entry's date, and a row is
/// dated by its own reading. The words follow the reader's clock and zone (the file holds moments,
/// not words), and a retained provider's header takes its newest live reading.
final class WidgetWordsVerificationTests: XCTestCase {
    /// 2026-12-23 14:05:00 UTC, when the app wrote the file.
    private let written = Date(timeIntervalSince1970: 1_798_034_700)

    /// A Mac set to a twelve-hour clock and Tokyo (UTC+9), reading a file written in UTC dates.
    private let tokyo: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return c
    }()
    private let us = Locale(identifier: "en_US")

    /// The system puts a narrow no-break space before "PM".
    private func plain(_ text: String?) -> String? {
        text?.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    private var session: WidgetBucket {
        WidgetBucket(
            id: "five_hour", label: "Current session", percent: 92,
            resetsAt: written.addingTimeInterval(-3_900), kind: "session"
        )
    }

    private func claude(retained: Bool, buckets: [WidgetBucket]) -> WidgetService {
        WidgetService(
            id: "claude", name: "Claude", icon: "sparkles", plan: nil, buckets: buckets, isRetained: retained,
            retainedAt: retained ? written.addingTimeInterval(-18_300) : nil,
            stateWord: retained ? "Not running" : nil
        )
    }

    private func moment(after seconds: TimeInterval) -> WidgetMoment {
        WidgetMoment(updatedAt: written, now: written.addingTimeInterval(seconds))
    }

    func testTheTimesAreWrittenInTheReadersClockAndZone() {
        let live = claude(retained: false, buckets: [session])
        // 13:00 UTC is 10 PM in Tokyo, where the entry at 14:05 UTC is 11:05 PM the same day.
        XCTAssertEqual(
            plain(WidgetEntryRules.rowNote(
                live, bucket: session, at: moment(after: 0), calendar: tokyo, locale: us
            )?.full), "reset 10:00 PM"
        )
        // An hour on it is past midnight there, and not in UTC: both stamps gain their day.
        XCTAssertEqual(
            plain(WidgetEntryRules.smallNote(live, at: moment(after: 3_600), calendar: tokyo, locale: us)?.full),
            "Last known Dec 23, 11:05 PM · reset Dec 23, 10:00 PM"
        )
        XCTAssertEqual(
            plain(WidgetEntryRules.updatedLine([live], at: moment(after: 3_600), calendar: tokyo, locale: us)),
            "Last known Dec 23, 11:05 PM"
        )
        XCTAssertEqual(
            plain(WidgetEntryRules.rowNote(
                claude(retained: true, buckets: [session]), bucket: session, at: moment(after: 0),
                calendar: tokyo, locale: us
            )?.full), "Last known 6:00 PM · Not running"
        )
    }

    func testARetainedProvidersHeaderTakesTheNewestOfItsFedReadings() {
        func fed(_ id: String, minutesBefore: Double) -> WidgetBucket {
            WidgetBucket(
                id: id, label: id, percent: 10, kind: "session",
                asOf: written.addingTimeInterval(-minutesBefore * 60)
            )
        }
        for buckets in [[fed("five_hour", minutesBefore: 50), fed("seven_day", minutesBefore: 2)],
                        [fed("five_hour", minutesBefore: 2), fed("seven_day", minutesBefore: 50)]] {
            XCTAssertEqual(
                WidgetEntryRules.updatedLine([claude(retained: true, buckets: buckets)], at: moment(after: 0)),
                "Updated 2 min ago"
            )
        }
    }
}
