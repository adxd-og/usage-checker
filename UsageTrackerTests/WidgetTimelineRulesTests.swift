import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U4: relative times move with the timeline entry's date, and an old
/// widget is dimmed and dated. WidgetKit reloads a placed widget every 15 to 60 minutes, so the
/// timeline itself carries what changes until then: an entry every five minutes of the file's
/// age, the hour at which it turns old, and midnight, when "14:05" becomes "23 Dec, 14:05".
final class WidgetTimelineRulesTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let locale = Locale(identifier: "en_GB")

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func entries(now: Date, updatedAt: Date?) -> [Date] {
        WidgetEntryRules.entryDates(now: now, updatedAt: updatedAt, calendar: calendar)
    }

    private func minutes(_ dates: [Date], after start: Date) -> [Double] {
        dates.map { $0.timeIntervalSince(start) / 60 }
    }

    func testAFreshFileHasAnEntryEveryFiveMinutesUntilTheHour() {
        let file = date(23, 14, 5)
        let dates = entries(now: file, updatedAt: file)
        XCTAssertEqual(
            minutes(Array(dates.dropLast()), after: file), [0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60]
        )
        XCTAssertEqual(dates.last, date(24, 0, 0))
    }

    func testAFileTwentyMinutesOldGoesOnFromItsNextMark() {
        let file = date(23, 14, 5)
        let dates = entries(now: date(23, 14, 25), updatedAt: file)
        XCTAssertEqual(minutes(Array(dates.dropLast()), after: file), [20, 25, 30, 35, 40, 45, 50, 55, 60])
        XCTAssertEqual(dates.last, date(24, 0, 0))
    }

    func testAReloadBetweenTwoMarksKeepsTheFilesMarks() {
        let file = date(23, 14, 5)
        let dates = entries(now: file.addingTimeInterval(22.5 * 60), updatedAt: file)
        XCTAssertEqual(minutes(Array(dates.dropLast()), after: file), [22.5, 25, 30, 35, 40, 45, 50, 55, 60])
    }

    func testTheEntryAtTheHourIsTheFirstOldOne() {
        let file = date(23, 14, 5)
        let old = entries(now: file, updatedAt: file).map { WidgetMoment(updatedAt: file, now: $0).isOld }
        XCTAssertEqual(old, Array(repeating: false, count: 12) + [true, true])
    }

    func testEveryEntryPrintsTheAgeTheFileThenHas() {
        // "just now" stands for five minutes at most: the next entry replaces it.
        let file = date(23, 14, 5)
        let live = WidgetService(id: "claude", name: "Claude", icon: "circle", plan: nil, buckets: [])
        let lines = entries(now: file, updatedAt: file).map {
            WidgetEntryRules.updatedLine(
                [live], at: WidgetMoment(updatedAt: file, now: $0), calendar: calendar, locale: locale
            )
        }
        XCTAssertEqual(lines, [
            "Updated just now", "Updated 5 min ago", "Updated 10 min ago", "Updated 15 min ago",
            "Updated 20 min ago", "Updated 25 min ago", "Updated 30 min ago", "Updated 35 min ago",
            "Updated 40 min ago", "Updated 45 min ago", "Updated 50 min ago", "Updated 55 min ago",
            "Last known 14:05", "Last known 23 Dec, 14:05",
        ])
    }

    func testAnOldFileHasOnlyItsDayLeftToChange() {
        let now = date(23, 14, 5)
        XCTAssertEqual(entries(now: now, updatedAt: date(23, 13, 5)), [now, date(24, 0, 0)])
        XCTAssertEqual(entries(now: now, updatedAt: date(20, 9, 0)), [now, date(24, 0, 0)])
    }

    func testNoFileIsOneEntry() {
        let now = date(23, 14, 5)
        XCTAssertEqual(entries(now: now, updatedAt: nil), [now])
    }

    func testMidnightInsideTheHourStandsBetweenTheMarks() {
        let file = date(23, 23, 52)
        let dates = entries(now: file, updatedAt: file)
        XCTAssertEqual(minutes(Array(dates.prefix(4)), after: file), [0, 5, 8, 10])
        XCTAssertEqual(dates.count, 14)
        XCTAssertEqual(dates.last, date(24, 0, 52))
        let closed = WidgetService(
            id: "antigravity", name: "Antigravity", icon: "circle", plan: nil, buckets: [],
            isRetained: true, retainedAt: date(23, 14, 5), stateWord: "Not running"
        )
        let rows = dates[1...2].map {
            WidgetEntryRules.rowNote(
                closed, bucket: nil, at: WidgetMoment(updatedAt: file, now: $0), calendar: calendar, locale: locale
            )?.full
        }
        XCTAssertEqual(rows, ["Last known 14:05 · Not running", "Last known 23 Dec, 14:05 · Not running"])
    }

    func testAClockSetBackDoesNotFillTheTimeline() {
        let now = date(23, 14, 5)
        let dates = entries(now: now, updatedAt: date(25, 14, 5))
        XCTAssertEqual(dates.count, 14)
        XCTAssertEqual(dates, dates.sorted())
        XCTAssertEqual(dates.first, now)
    }
}
