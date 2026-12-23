import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U4: the timeline carries an entry every five minutes of the file's
/// age, the hour at which it turns old, midnight, and the file's own resets: at most
/// twenty-four, in order, none twice. Here the moments fall on top of each other, and the next
/// midnight is a day that is not twenty-four hours long.
final class WidgetTimelineVerificationTests: XCTestCase {
    private func gregorian(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func date(
        _ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int
    ) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func claude(resets: [Date]) -> WidgetService {
        WidgetService(
            id: "claude", name: "Claude", icon: "sparkles", plan: nil,
            buckets: resets.enumerated().map { index, reset in
                WidgetBucket(id: "w\(index)", label: "Window", percent: 10, resetsAt: reset, kind: "weekly")
            }
        )
    }

    private func assertStrictlyIncreasing(_ dates: [Date], file: StaticString = #filePath, line: UInt = #line) {
        for (earlier, later) in zip(dates, dates.dropFirst()) {
            XCTAssertLessThan(earlier, later, file: file, line: line)
        }
    }

    func testResetsThatCoincideWithEachOtherOrWithAMarkAddNoSecondEntry() {
        let utc = gregorian("UTC")
        let written = date(utc, 2026, 12, 23, 14, 5)
        // Twenty windows: ten reset at 14:12 (not a mark), ten on the marks and the hour.
        let onMarks = (1...9).map { written.addingTimeInterval(Double($0) * 300) }
        let resets = Array(repeating: written.addingTimeInterval(7 * 60), count: 10)
            + onMarks + [written.addingTimeInterval(3_600)]

        let dates = WidgetEntryRules.entryDates(
            now: written, updatedAt: written,
            turns: WidgetEntryRules.turns([claude(resets: resets)]), calendar: utc
        )

        assertStrictlyIncreasing(dates)
        XCTAssertLessThanOrEqual(dates.count, 24)
        // The fourteen entries of a fresh file, and the one moment that was not among them.
        XCTAssertEqual(dates.count, 15)
        XCTAssertTrue(dates.contains(written.addingTimeInterval(7 * 60)))
    }

    func testAMarkThatFallsOnMidnightIsOneEntry() {
        let utc = gregorian("UTC")
        let written = date(utc, 2026, 12, 23, 23, 5)
        let dates = WidgetEntryRules.entryDates(now: written, updatedAt: written, calendar: utc)

        assertStrictlyIncreasing(dates)
        XCTAssertEqual(dates.filter { $0 == date(utc, 2026, 12, 24, 0, 0) }.count, 1)
        XCTAssertEqual(dates.count, 13)
    }

    func testTheMidnightEntryIsTheCalendarsNextDayAcrossADaylightSavingChange() {
        let berlin = gregorian("Europe/Berlin")
        // 28 Mar 2027 has 23 hours, 31 Oct 2027 has 25.
        for (day, next) in [((3, 28), (3, 29)), ((10, 31), (11, 1))] {
            let now = date(berlin, 2027, day.0, day.1, 12, 0)
            let dates = WidgetEntryRules.entryDates(
                now: now, updatedAt: now.addingTimeInterval(-2 * 3_600), calendar: berlin
            )
            XCTAssertEqual(dates, [now, date(berlin, 2027, next.0, next.1, 0, 0)], "\(day)")
        }
    }
}
