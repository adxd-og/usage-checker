import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U4: the app-group file outlives an update. The widget of this build
/// reads what 4.4.0 wrote (no `writtenAt`, no `retainedAt`, no `stateWord`, no `asOf`) and must
/// show it, not only decode it. The JSON below is the 4.4.0 writer's shape, typed out.
final class WidgetFileVerificationTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let locale = Locale(identifier: "en_GB")

    /// 2026-12-23 14:05:00 UTC, the file's `updatedAt`.
    private let at = Date(timeIntervalSince1970: 1_798_034_700)

    private func file440() throws -> WidgetSnapshot {
        let json = """
        {"services": [
           {"id": "antigravity", "name": "Antigravity", "icon": "circle.grid.cross", "plan": "Pro",
            "buckets": [{"id": "antigravity_gemini", "label": "Gemini models", "percent": 62,
                         "resetsAt": "2026-12-23T19:00:00Z", "kind": "weekly"}],
            "isRetained": true},
           {"id": "claude", "name": "Claude", "icon": "sparkles", "plan": "Max 5x",
            "buckets": [{"id": "five_hour", "label": "Current session", "percent": 23,
                         "resetsAt": "2026-12-23T16:30:00Z", "kind": "session"}],
            "isRetained": false}],
         "updatedAt": "2026-12-23T14:05:00Z", "showsRemaining": false,
         "enabledProviders": 2, "enabledProviderIDs": ["antigravity", "claude"]}
        """
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(WidgetSnapshot.self, from: Data(json.utf8))
    }

    private func moment(_ file: WidgetSnapshot, after seconds: TimeInterval) -> WidgetMoment {
        WidgetMoment(updatedAt: file.ageFrom, now: at.addingTimeInterval(seconds))
    }

    func testARetainedProviderOfAn440FileIsCalledLastKnownWithNoDateItWasNeverGiven() throws {
        let file = try file440()
        let closed = try XCTUnwrap(file.service(id: "antigravity"))
        let fresh = moment(file, after: 300)
        let bare = WidgetNote("Last known")

        XCTAssertEqual(
            WidgetEntryRules.rowNote(
                closed, bucket: closed.buckets.first, at: fresh, calendar: calendar, locale: locale
            ), bare
        )
        XCTAssertEqual(WidgetEntryRules.smallNote(closed, at: fresh, calendar: calendar, locale: locale), bare)
        XCTAssertNil(WidgetEntryRules.updatedLine([closed], at: fresh, calendar: calendar, locale: locale))
        XCTAssertTrue(WidgetEntryRules.isDimmed(closed, bucket: closed.buckets.first, at: fresh))
    }

    func testALiveProviderOfAn440FileIsAgedByItsNumbersDateAndTurnsOldAnHourAfterIt() throws {
        let file = try file440()
        XCTAssertNil(file.writtenAt)
        let claude = try XCTUnwrap(file.service(id: "claude"))
        let session = claude.buckets.first

        let fresh = moment(file, after: 300)
        XCTAssertEqual(
            WidgetEntryRules.updatedLine(file.services, at: fresh, calendar: calendar, locale: locale),
            "Updated 5 min ago"
        )
        XCTAssertEqual(
            WidgetEntryRules.rowNote(claude, bucket: session, at: fresh, calendar: calendar, locale: locale),
            WidgetNote("in 2h")
        )
        XCTAssertFalse(WidgetEntryRules.isDimmed(claude, bucket: session, at: fresh))

        let old = moment(file, after: 3_600)
        XCTAssertEqual(
            WidgetEntryRules.updatedLine(file.services, at: old, calendar: calendar, locale: locale),
            "Last known 14:05"
        )
        XCTAssertTrue(WidgetEntryRules.isDimmed(claude, bucket: session, at: old))
    }
}
