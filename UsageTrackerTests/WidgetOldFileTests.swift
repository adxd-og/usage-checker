import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U4: once the snapshot is old, the widget's numbers are dimmed and the
/// widget is dated (finding O6: after Brioche quit, it aged silently). Old is an hour since Brioche
/// last wrote the file, the session's ruling: WidgetKit reloads a placed widget every 15 to 60
/// minutes, so the CLI's ten minutes would dim one whose app is running.
final class WidgetOldFileTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let locale = Locale(identifier: "en_GB")
    /// 2026-12-23 14:05:00 UTC, when the app last wrote.
    private let at = Date(timeIntervalSince1970: 1_798_034_700)

    private func after(_ seconds: TimeInterval) -> WidgetMoment {
        WidgetMoment(updatedAt: at, now: at.addingTimeInterval(seconds))
    }

    private func bucket(_ id: String, resetsAt: Date? = nil) -> WidgetBucket {
        WidgetBucket(id: "\(id)_session", label: "Current session", percent: 40, resetsAt: resetsAt, kind: "session")
    }

    private func service(_ id: String, retained: Bool = false) -> WidgetService {
        WidgetService(
            id: id, name: id.capitalized, icon: "circle", plan: nil, buckets: [bucket(id)], isRetained: retained,
            retainedAt: retained ? at.addingTimeInterval(-86_400) : nil, stateWord: retained ? "Not running" : nil
        )
    }

    private func line(_ services: [WidgetService], _ moment: WidgetMoment) -> String? {
        WidgetEntryRules.updatedLine(services, at: moment, calendar: calendar, locale: locale)
    }

    private func rowNote(_ service: WidgetService, _ bucket: WidgetBucket?, _ moment: WidgetMoment) -> String? {
        WidgetEntryRules.rowNote(service, bucket: bucket, at: moment, calendar: calendar, locale: locale)?.full
    }

    // MARK: - When, and what is dimmed

    func testAFileIsOldFromTheHourOn() {
        XCTAssertEqual(WidgetMoment.oldAfter, 3_600)
        XCTAssertFalse(after(0).isOld)
        XCTAssertFalse(after(600).isOld, "the CLI's ten minutes are not the widget's")
        XCTAssertFalse(after(3_599).isOld)
        XCTAssertTrue(after(3_600).isOld)
        XCTAssertTrue(after(86_400).isOld)
        XCTAssertFalse(after(-3_600).isOld, "the clock was set back")
    }

    func testAnOldFileDimsEveryRow() {
        for (retained, seconds, dimmed) in [(false, 0.0, false), (true, 0, true), (false, 3_600, true), (true, 3_600, true)] {
            let shown = service("claude", retained: retained)
            for row in [shown.buckets.first, nil] {
                XCTAssertEqual(
                    WidgetEntryRules.isDimmed(shown, bucket: row, at: after(seconds)), dimmed,
                    "retained \(retained), \(seconds) s, \(row == nil ? "spend" : "window")"
                )
            }
        }
    }

    func testAFileWrittenAMinuteAgoIsNotOldHoweverOldItsReadingsAre() throws {
        // Every provider's state is a failure, so the numbers' date is the closed one's, a day
        // back. Grok is signed out and still sums its local dollars: it is not last known.
        let now = at.addingTimeInterval(86_400)
        let closed = Fixture.snapshot(
            id: "antigravity", displayName: "Antigravity",
            buckets: [Fixture.bucket(id: "antigravity_gemini", percent: 62)], state: .notRunning, at: at
        )
        let grok = Fixture.snapshot(id: "grok", displayName: "Grok", weekCost: 12, state: .notSignedIn, at: now)
        let file = WidgetBridge.snapshot(
            from: [closed, grok], at: at, mode: .used, polled: ["antigravity", "grok"],
            writtenAt: now.addingTimeInterval(-60)
        )
        let shown = try XCTUnwrap(file.service(id: "grok"))
        XCTAssertFalse(shown.isRetained)
        let moment = WidgetMoment(updatedAt: file.ageFrom, now: now)
        XCTAssertFalse(moment.isOld)
        XCTAssertFalse(WidgetEntryRules.isDimmed(shown, bucket: nil, at: moment))
        XCTAssertNil(rowNote(shown, nil, moment))
        XCTAssertNil(WidgetEntryRules.smallNote(shown, at: moment, calendar: calendar, locale: locale))
        XCTAssertEqual(line([shown], moment), "Updated 1 min ago")
    }

    // MARK: - The line that dates the widget

    func testAnOldFileIsDatedInsteadOfUpdated() {
        XCTAssertEqual(line([service("claude")], after(3_599)), "Updated 59 min ago")
        XCTAssertEqual(line([service("claude")], after(3_600)), "Last known 14:05")
        XCTAssertEqual(line([service("claude")], after(86_400)), "Last known 23 Dec, 14:05")
    }

    func testAnOldFileDatesTheLiveProvidersAmongRetainedOnes() {
        XCTAssertEqual(line([service("antigravity", retained: true), service("claude")], after(3_600)), "Last known 14:05")
    }

    func testOnlyRetainedProvidersKeepTheirOwnDates() {
        XCTAssertNil(line([service("claude", retained: true), service("antigravity", retained: true)], after(7_200)))
    }

    // MARK: - The rows

    func testAnOldFileKeepsAResetThatIsStillAhead() {
        let week = bucket("claude", resetsAt: at.addingTimeInterval(4 * 86_400))
        XCTAssertEqual(rowNote(service("claude"), week, after(86_400)), "in 3d")
        XCTAssertNil(rowNote(service("claude"), bucket("claude"), after(86_400)), "a window without one")
    }

    func testAnOldFilesRetainedRowsKeepTheirOwnDate() {
        XCTAssertEqual(
            rowNote(service("antigravity", retained: true), bucket("antigravity", resetsAt: at), after(3_600)),
            "Last known 22 Dec, 14:05 · Not running"
        )
    }

    func testTheSmallWidgetIsDatedInAnOldFile() {
        XCTAssertNil(WidgetEntryRules.smallNote(service("claude"), at: after(3_599), calendar: calendar, locale: locale))
        XCTAssertEqual(
            WidgetEntryRules.smallNote(service("claude"), at: after(3_600), calendar: calendar, locale: locale),
            WidgetNote(full: "Last known 14:05", short: "14:05", shortest: "14:05")
        )
    }

    // MARK: - The gallery's sample

    func testTheSampleIsMeasuredAtItsOwnDate() {
        // It is dated once per process: against the clock it would turn old in the gallery.
        let later = WidgetSnapshot.placeholder.updatedAt.addingTimeInterval(7_200)
        XCTAssertEqual(
            WidgetEntryRules.entryDate(read: nil, isPreview: true, now: later), WidgetSnapshot.placeholder.updatedAt
        )
        XCTAssertEqual(WidgetEntryRules.entryDate(read: nil, isPreview: false, now: later), later)
        let real = WidgetSnapshot(services: [service("claude")], updatedAt: at)
        XCTAssertEqual(WidgetEntryRules.entryDate(read: real, isPreview: true, now: later), later)
    }
}
