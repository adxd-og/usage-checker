import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U4: a window whose reset has passed at the entry's date reads "reset
/// 13:00" in place of "now", keeps its percent and is dimmed. The percent is from before the
/// reset, and nobody has read the one after it. One test per kind of row, file fresh and old.
final class WidgetPassedResetTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let locale = Locale(identifier: "en_GB")

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// The file was written at 12:45 on 23 Dec.
    private func moment(_ now: Date) -> WidgetMoment { WidgetMoment(updatedAt: date(23, 12, 45), now: now) }

    private var session: WidgetBucket {
        WidgetBucket(id: "five_hour", label: "Current session", percent: 92, resetsAt: date(23, 13, 0), kind: "session")
    }
    private var week: WidgetBucket {
        WidgetBucket(id: "seven_day", label: "All models", percent: 60, resetsAt: date(26, 9, 0), kind: "weekly")
    }

    private func claude(_ buckets: [WidgetBucket], retained: Bool = false) -> WidgetService {
        WidgetService(
            id: "claude", name: "Claude", icon: "sparkles", plan: nil, buckets: buckets, isRetained: retained,
            retainedAt: retained ? date(23, 12, 40) : nil, stateWord: retained ? "Not running" : nil
        )
    }

    private func rowNote(_ bucket: WidgetBucket?, at now: Date, retained: Bool = false) -> String? {
        WidgetEntryRules.rowNote(
            claude([session, week], retained: retained), bucket: bucket, at: moment(now), calendar: calendar, locale: locale
        )?.full
    }

    private func isDimmed(_ bucket: WidgetBucket?, at now: Date) -> Bool {
        WidgetEntryRules.isDimmed(claude([session, week]), bucket: bucket, at: moment(now))
    }

    private func smallNote(at now: Date) -> WidgetNote? {
        WidgetEntryRules.smallNote(claude([session, week]), at: moment(now), calendar: calendar, locale: locale)
    }

    func testALiveRowPastItsResetSaysWhenItReset() {
        let entries = [date(23, 12, 45), date(23, 12, 59), date(23, 13, 0), date(23, 13, 40)]
        XCTAssertEqual(entries.map { rowNote(session, at: $0) }, ["in 15m", "in 1m", "reset 13:00", "reset 13:00"])
        XCTAssertEqual(entries.map { isDimmed(session, at: $0) }, [false, false, true, true])
        XCTAssertEqual(rowNote(week, at: date(23, 13, 40)), "in 2d", "the row beside it is still live")
        XCTAssertFalse(isDimmed(week, at: date(23, 13, 40)))
    }

    func testInAnOldFileOnlyAPassedResetIsReworded() {
        let nextDay = date(24, 9, 0)
        XCTAssertEqual(rowNote(session, at: nextDay), "reset 23 Dec, 13:00")
        XCTAssertEqual(rowNote(week, at: nextDay), "in 2d")
        XCTAssertTrue(isDimmed(session, at: nextDay))
        XCTAssertTrue(isDimmed(week, at: nextDay))
    }

    func testTheSmallRingPastItsResetSaysWhenItReset() {
        XCTAssertNil(smallNote(at: date(23, 12, 59)))
        XCTAssertEqual(smallNote(at: date(23, 13, 40)), WidgetNote("reset 13:00"))
        XCTAssertTrue(isDimmed(session, at: date(23, 13, 40)))
    }

    func testTheSmallRingOfAnOldFileSaysBoth() {
        XCTAssertEqual(
            smallNote(at: date(23, 14, 0)),
            WidgetNote(full: "Last known 12:45 · reset 13:00", short: "12:45 · reset 13:00", shortest: "12:45")
        )
    }

    func testARetainedRowPastItsResetKeepsItsOwnDate() {
        XCTAssertEqual(rowNote(session, at: date(23, 13, 40), retained: true), "Last known 12:40 · Not running")
    }

    func testAFreshFedWindowPastItsResetReadsAsALiveOne() {
        var fed = session
        fed.asOf = date(23, 12, 44)
        XCTAssertEqual(rowNote(fed, at: date(23, 13, 10), retained: true), "reset 13:00")
    }

    func testARowWithoutAResetIsLeftAsItWas() {
        let limit = WidgetBucket(id: "extra_usage", label: "Spend limit", percent: 80, kind: "other")
        for row in [limit, nil] {
            XCTAssertNil(rowNote(row, at: date(23, 13, 40)))
            XCTAssertFalse(isDimmed(row, at: date(23, 13, 40)))
            XCTAssertNil(rowNote(row, at: date(23, 14, 0)))
            XCTAssertTrue(isDimmed(row, at: date(23, 14, 0)), "the file is old by then")
        }
    }

    // MARK: - The single row at five providers

    private func rows(_ buckets: [WidgetBucket], limit: Int = 1, at now: Date) -> [String] {
        WidgetEntryRules.windowRows(of: claude(buckets), limit: limit, at: moment(now)).map(\.id)
    }

    func testTheSingleRowGoesToAWindowWhoseResetIsAhead() {
        XCTAssertEqual(rows([session, week], at: date(23, 12, 59)), ["five_hour"])
        XCTAssertEqual(rows([session, week], at: date(23, 13, 0)), ["seven_day"])
    }

    func testWithEveryWindowResetTheSingleRowIsTheFullestAsBefore() {
        var pastWeek = week
        pastWeek.resetsAt = date(23, 12, 50)
        XCTAssertEqual(rows([session, pastWeek], at: date(23, 13, 40)), ["five_hour"])
        // A promotional pool does not take the row from a window that counts, reset or not.
        let promo = WidgetBucket(id: "promo_pool", label: "Promo", percent: 10, resetsAt: date(26, 9, 0), kind: "other")
        XCTAssertEqual(rows([session, promo], at: date(23, 13, 40)), ["five_hour"])
    }

    func testTwoRowsKeepAWindowThatHasReset() {
        XCTAssertEqual(rows([session, week], limit: 2, at: date(23, 13, 40)), ["five_hour", "seven_day"])
    }
}
