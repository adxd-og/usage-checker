import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U4: a retained provider's row says "Last known 14:05 · Not running"
/// (`RetainedCopy`'s words) in place of its reset (findings O6, S1: it was dimmed, never dated).
final class WidgetRetainedRowTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let locale = Locale(identifier: "en_GB")

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// Read at 17:40 on 23 Dec from a file written that moment.
    private var moment: WidgetMoment { WidgetMoment(updatedAt: date(23, 17, 40), now: date(23, 17, 40)) }

    private func service(retained: Bool, at stamp: Date? = nil, state: String? = nil) -> WidgetService {
        WidgetService(
            id: "antigravity", name: "Antigravity", icon: "circle.grid.cross", plan: nil,
            buckets: [WidgetBucket(id: "antigravity_gemini", label: "Gemini models", percent: 62, kind: "weekly")],
            isRetained: retained, retainedAt: stamp, stateWord: state
        )
    }

    private func rowNote(_ service: WidgetService, bucket: WidgetBucket?) -> WidgetNote? {
        WidgetEntryRules.rowNote(service, bucket: bucket, at: moment, calendar: calendar, locale: locale)
    }

    /// The note of a window of the provider's own fetch, which carries no date.
    private func rowNote(_ service: WidgetService, resetsAt: Date?) -> WidgetNote? {
        rowNote(service, bucket: WidgetBucket(
            id: "antigravity_gemini", label: "Gemini models", percent: 62, resetsAt: resetsAt, kind: "weekly"
        ))
    }

    // MARK: - The words

    func testTodaysReadingIsDatedAndSaysWhy() {
        XCTAssertEqual(
            WidgetCopy.lastKnown(at: date(23, 14, 5), state: "Not running", now: moment.now, calendar: calendar, locale: locale),
            WidgetNote(full: "Last known 14:05 · Not running", short: "14:05 · Not running", shortest: "14:05")
        )
    }

    func testYesterdaysReadingCarriesItsDay() {
        XCTAssertEqual(
            WidgetCopy.lastKnown(at: date(22, 14, 5), state: "Not running", now: moment.now, calendar: calendar, locale: locale),
            WidgetNote(
                full: "Last known 22 Dec, 14:05 · Not running", short: "22 Dec, 14:05 · Not running", shortest: "22 Dec, 14:05"
            )
        )
    }

    func testAReadingFromLastYearCarriesTheYear() {
        let newYear = calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 9))!
        XCTAssertEqual(
            WidgetCopy.lastKnown(at: date(31, 23, 55), state: "Error", now: newYear, calendar: calendar, locale: locale).full,
            "Last known 31 Dec 2026, 23:55 · Error"
        )
    }

    func testAReadingWithoutADateIsStillCalledLastKnown() {
        // A file 4.4.0 wrote: flagged, no date, no word.
        XCTAssertEqual(
            WidgetCopy.lastKnown(at: nil, state: nil, now: moment.now, calendar: calendar, locale: locale), WidgetNote("Last known")
        )
        XCTAssertEqual(
            WidgetCopy.lastKnown(at: nil, state: "Not running", now: moment.now, calendar: calendar, locale: locale),
            WidgetNote(full: "Last known · Not running", short: "Last known", shortest: "Last known")
        )
    }

    // MARK: - The row

    func testARetainedRowSaysItInPlaceOfItsReset() {
        let closed = service(retained: true, at: date(23, 14, 5), state: "Not running")
        for reset in [date(23, 13, 0), date(23, 19, 0), date(26, 9, 0)] {
            XCTAssertEqual(rowNote(closed, resetsAt: reset)?.full, "Last known 14:05 · Not running", "\(reset)")
        }
    }

    func testARetainedRowWithNoResetSaysItToo() {
        let closed = service(retained: true, at: date(23, 14, 5), state: "Sign in")
        XCTAssertEqual(rowNote(closed, resetsAt: nil)?.full, "Last known 14:05 · Sign in", "a window without one")
        XCTAssertEqual(rowNote(closed, bucket: nil)?.full, "Last known 14:05 · Sign in", "a windowless account's dollars")
    }

    func testALiveRowStillCountsDown() {
        let live = service(retained: false)
        XCTAssertEqual(rowNote(live, resetsAt: date(23, 19, 57)), WidgetNote("in 2h"))
        XCTAssertEqual(rowNote(live, resetsAt: date(23, 17, 0)), WidgetNote("reset 17:00"))
        XCTAssertNil(rowNote(live, resetsAt: nil))
    }

    func testTheRowAndTheTileGiveTheSameStamp() throws {
        let stamp = try XCTUnwrap(RetainedCopy.lastKnownStamp(
            for: Fixture.snapshot(
                id: "antigravity", buckets: [Fixture.bucket(id: "antigravity_gemini", percent: 62)],
                state: .notRunning, at: date(22, 14, 5)
            ),
            now: moment.now, calendar: calendar, locale: locale
        ))
        let row = rowNote(service(retained: true, at: date(22, 14, 5), state: "Not running"), resetsAt: nil)
        XCTAssertEqual(row?.full, "\(RetainedCopy.lastKnownTitle) \(stamp) · Not running")
    }

    // MARK: - A window with a date of its own

    /// Claude signed out since 09:12 while Claude Code's status line feeds the session.
    private func fedSnapshot(readAt: Date) -> ServiceSnapshot {
        Fixture.snapshot(
            id: "claude", displayName: "Claude",
            buckets: [
                Fixture.bucket(
                    id: "five_hour", label: "Current session", percent: 62, resetsAt: date(23, 19, 57),
                    kind: .session, source: .statusLine, asOf: readAt
                ),
                Fixture.bucket(
                    id: "seven_day_opus", label: "Opus only", percent: 70, resetsAt: date(26, 9, 0), kind: .modelSpecific
                ),
            ],
            state: .notSignedIn, at: date(23, 9, 12)
        )
    }

    /// The same as the app's file has it.
    private func fedClaude(readAt: Date) throws -> WidgetService {
        try XCTUnwrap(WidgetBridge.widgetServices(from: [fedSnapshot(readAt: readAt)]).first)
    }

    func testAWindowClaudeCodeFedIsALiveRowWhileItsReadingIsFresh() throws {
        let claude = try fedClaude(readAt: date(23, 17, 39))
        let session = claude.buckets.first
        XCTAssertTrue(claude.isRetained)
        XCTAssertEqual(rowNote(claude, bucket: session), WidgetNote("in 2h"))
        XCTAssertFalse(WidgetEntryRules.isDimmed(claude, bucket: session, at: moment))
    }

    func testAFedWindowAnHourOldIsDatedByItsOwnReading() throws {
        let claude = try fedClaude(readAt: date(23, 16, 40))
        let session = claude.buckets.first
        XCTAssertEqual(
            rowNote(claude, bucket: session)?.full, "Last known 16:40 · \(RetainedCopy.chipText(for: .notSignedIn))"
        )
        XCTAssertTrue(WidgetEntryRules.isDimmed(claude, bucket: session, at: moment))
    }

    func testARowWithNoDateOfItsOwnTakesTheProviders() throws {
        let claude = try fedClaude(readAt: date(23, 17, 39))
        let opus = claude.buckets.last
        XCTAssertEqual(
            rowNote(claude, bucket: opus)?.full, "Last known 09:12 · \(RetainedCopy.chipText(for: .notSignedIn))"
        )
        XCTAssertTrue(WidgetEntryRules.isDimmed(claude, bucket: opus, at: moment))
        XCTAssertTrue(WidgetEntryRules.isDimmed(claude, bucket: nil, at: moment), "a spend row")
        XCTAssertFalse(WidgetEntryRules.isDimmed(service(retained: false), bucket: opus, at: moment), "a live provider")
    }

    func testTheWidgetDatesAFedWindowAsTheMCPAnswerDoes() throws {
        let readAt = date(23, 14, 5)
        let claude = try fedClaude(readAt: readAt)
        XCTAssertEqual(rowNote(claude, bucket: claude.buckets.first)?.shortest, "14:05")
        let file = StatusFileWriter.build(
            aliases: .none, services: [fedSnapshot(readAt: readAt)], costs: [:], agents: .none, now: moment.now
        )
        let advice = MCPSummary.advice(for: file, now: moment.now, calendar: calendar, locale: locale)
        XCTAssertTrue(advice.contains("last seen at 14:05"), advice)
    }

    // MARK: - The small widget, which has no rows

    func testTheSmallWidgetSaysItUnderItsRing() {
        let closed = service(retained: true, at: date(23, 14, 5), state: "Not running")
        XCTAssertEqual(
            WidgetEntryRules.smallNote(closed, at: moment, calendar: calendar, locale: locale),
            WidgetNote(full: "Last known 14:05 · Not running", short: "14:05 · Not running", shortest: "14:05")
        )
    }

    func testALiveSmallWidgetHasNoLineUnderItsRing() {
        XCTAssertNil(WidgetEntryRules.smallNote(service(retained: false), at: moment, calendar: calendar, locale: locale))
    }

    func testTheSmallWidgetOfAFedSessionIsLive() throws {
        let claude = try fedClaude(readAt: date(23, 17, 39))
        XCTAssertEqual(claude.headlineBucket?.id, "five_hour")
        XCTAssertNil(WidgetEntryRules.smallNote(claude, at: moment, calendar: calendar, locale: locale))
        XCTAssertFalse(WidgetEntryRules.isDimmed(claude, bucket: claude.headlineBucket, at: moment))
    }
}
