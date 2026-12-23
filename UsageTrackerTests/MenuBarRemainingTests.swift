import XCTest
@testable import Omelette

/// The menu bar has room for a 22 pt bar and two digits; everything else it has to
/// say is in the status item's tooltip. Both count down when the switch is on.
/// Spec § "Surfaces that switch" — "Menu bar: MenuBarLabel (number, bar width,
/// tooltip text in StatusBarController)".
final class MenuBarRemainingTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let locale = Locale(identifier: "en_GB")

    private func moment(day: Int, hour: Int, minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))!
    }

    // MARK: - The tooltip's per-provider line

    func testALiveProviderDropsTheWordUsageAndSaysWhatIsLeft() {
        let service = Fixture.snapshot(
            id: "claude", displayName: "Claude",
            buckets: [Fixture.bucket(id: "seven_day", percent: 37, kind: .weekly)]
        )
        XCTAssertEqual(
            MenuBarLabel.text(for: service, mode: .used, now: moment(day: 5, hour: 17, minute: 40),
                              calendar: calendar, locale: locale),
            "Claude usage 37%"
        )
        XCTAssertEqual(
            MenuBarLabel.text(for: service, mode: .remaining, now: moment(day: 5, hour: 17, minute: 40),
                              calendar: calendar, locale: locale),
            "Claude 63% left"
        )
    }

    func testARetainedProviderKeepsItsStampAndItsReason() {
        let service = Fixture.snapshot(
            id: "antigravity", displayName: "Antigravity",
            buckets: [Fixture.bucket(id: "antigravity_gemini", percent: 62, kind: .weekly)],
            state: .notRunning,
            stateMessage: "Antigravity isn't running",
            at: moment(day: 5, hour: 14, minute: 5)
        )
        XCTAssertEqual(
            MenuBarLabel.text(for: service, mode: .remaining, now: moment(day: 5, hour: 17, minute: 40),
                              calendar: calendar, locale: locale),
            "Antigravity: last known 38% left (as of 14:05) — Not running"
        )
    }

    func testTheDefaultIsStillUsedSoNothingElseHadToChange() {
        let service = Fixture.snapshot(
            id: "claude", displayName: "Claude",
            buckets: [Fixture.bucket(id: "seven_day", percent: 37, kind: .weekly)]
        )
        XCTAssertEqual(
            MenuBarLabel.text(for: service, now: moment(day: 5, hour: 17, minute: 40),
                              calendar: calendar, locale: locale),
            "Claude usage 37%"
        )
    }

    // MARK: - The whole tooltip

    private func snapshot(_ services: [ServiceSnapshot], at date: Date) -> UsageSnapshot {
        UsageSnapshot(services: services, fetchedAt: date, isStale: false, lastError: nil)
    }

    func testTheTooltipCountsEveryWindowDown() {
        let now = moment(day: 5, hour: 17, minute: 40)
        let claude = Fixture.snapshot(
            id: "claude", displayName: "Claude", plan: "Max 20x",
            buckets: [
                Fixture.bucket(id: "five_hour", label: "Current session", percent: 42, kind: .session),
                Fixture.bucket(id: "seven_day", label: "All models", percent: 18, kind: .weekly),
            ],
            weekCost: 15.6,
            at: now
        )
        let text = StatusBarController.tooltipText(
            snapshot: snapshot([claude], at: now), mode: .remaining,
            now: now, calendar: calendar, locale: locale
        )
        XCTAssertEqual(text, """
        Claude Max 20x
          Current session: 58% left
          All models: 82% left
          Last 7 days: $15.60 (API-equivalent)

        Updated just now
        """)
    }

    /// Spec 2026-12-23 UX pass § U5, S31: the tooltip's age is every other surface's.
    func testTheTooltipsAgeIsWrittenAsEverywhereElse() {
        let now = moment(day: 5, hour: 17, minute: 40)
        func lastLine(age: TimeInterval) -> String? {
            let claude = Fixture.snapshot(
                id: "claude", displayName: "Claude",
                buckets: [Fixture.bucket(id: "five_hour", label: "Current session", percent: 42, kind: .session)],
                at: now
            )
            return StatusBarController.tooltipText(
                snapshot: snapshot([claude], at: now.addingTimeInterval(-age)), mode: .used,
                now: now, calendar: calendar, locale: locale
            ).components(separatedBy: "\n").last
        }
        XCTAssertEqual(lastLine(age: 40), "Updated 40s ago")
        XCTAssertEqual(lastLine(age: 5 * 60), "Updated 5m ago")
        XCTAssertEqual(lastLine(age: 65 * 60), "Updated 1h ago")
    }

    func testTheTooltipReadsAsItAlwaysDidWhenTheSwitchIsOff() {
        let now = moment(day: 5, hour: 17, minute: 40)
        let claude = Fixture.snapshot(
            id: "claude", displayName: "Claude", plan: "Max 20x",
            buckets: [Fixture.bucket(id: "five_hour", label: "Current session", percent: 42, kind: .session)],
            at: now
        )
        let text = StatusBarController.tooltipText(
            snapshot: snapshot([claude], at: now), mode: .used,
            now: now, calendar: calendar, locale: locale
        )
        XCTAssertTrue(text.contains("  Current session: 42%"), text)
        XCTAssertFalse(text.contains("left"), "used mode adds no word: \(text)")
    }

    func testAnUntouchedWeeklyIsStillHiddenWhenTheAppCountsDown() {
        // Which windows appear is a question about usage: a window nobody has
        // touched is still the untouched one at "100% left".
        let now = moment(day: 5, hour: 17, minute: 40)
        let service = Fixture.snapshot(
            id: "claude", displayName: "Claude", plan: "Max 20x",
            buckets: [
                Fixture.bucket(id: "five_hour", label: "Current session", percent: 42, kind: .session),
                Fixture.bucket(id: "seven_day_opus", label: "Opus only", percent: 0, kind: .modelSpecific),
            ],
            at: now
        )
        let text = StatusBarController.tooltipText(
            snapshot: snapshot([service], at: now), mode: .remaining,
            now: now, calendar: calendar, locale: locale
        )
        XCTAssertFalse(text.contains("Opus only"), "an untouched window must not appear as 100% left: \(text)")
    }

    func testTheTooltipPrintsCloudSessionCreditsAsDollarsInBothModes() {
        // Cloud session credits spec: a credit pool is money, not a window counting
        // down. Its line says what the Claude tab's row says, in the tooltip's locale,
        // whichever way the percentages count.
        let now = moment(day: 5, hour: 17, minute: 40)
        let claude = Fixture.snapshot(
            id: "claude", displayName: "Claude", plan: "Max 20x",
            buckets: [
                Fixture.bucket(id: "seven_day", label: "All models", percent: 69, kind: .weekly),
                Fixture.cloudCredits,
            ],
            at: now
        )
        let us = Locale(identifier: "en_US")
        let used = StatusBarController.tooltipText(
            snapshot: snapshot([claude], at: now), mode: .used, now: now, calendar: calendar, locale: us
        )
        XCTAssertEqual(used, """
        Claude Max 20x
          All models: 69%
          Cloud session credits: $231 / $250

        Updated just now
        """)
        let remaining = StatusBarController.tooltipText(
            snapshot: snapshot([claude], at: now), mode: .remaining, now: now, calendar: calendar, locale: us
        )
        XCTAssertEqual(remaining, """
        Claude Max 20x
          All models: 31% left
          Cloud session credits: $231 / $250

        Updated just now
        """)
    }

    func testARetainedProviderHeadsItsBlockWithTheLastKnownLine() {
        let now = moment(day: 5, hour: 17, minute: 40)
        let service = Fixture.snapshot(
            id: "antigravity", displayName: "Antigravity", plan: "Pro",
            buckets: [Fixture.bucket(id: "antigravity_gemini", label: "Gemini models", percent: 62, kind: .weekly)],
            state: .notRunning,
            at: moment(day: 5, hour: 14, minute: 5)
        )
        let text = StatusBarController.tooltipText(
            snapshot: snapshot([service], at: moment(day: 5, hour: 14, minute: 5)),
            mode: .remaining, now: now, calendar: calendar, locale: locale
        )
        XCTAssertTrue(text.hasPrefix("Antigravity: last known 38% left (as of 14:05) — Not running"), text)
        XCTAssertTrue(text.contains("  Gemini models: 38% left"), text)
    }

    /// Spec 2026-12-23 UX pass § U2, S8: the heading speaks for the window behind its number. Where the
    /// windows are not all as old as that, each says for itself when it is last known.
    func testTheTooltipDatesEachWindowByItsOwnReading() {
        let now = moment(day: 5, hour: 17, minute: 40)
        func block(_ claude: ServiceSnapshot) -> String {
            StatusBarController.tooltipText(
                snapshot: snapshot([claude], at: now), mode: .used, now: now, calendar: calendar, locale: locale
            )
        }
        XCTAssertEqual(block(Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: now)), """
        Claude usage 99% — Error
          Current session: 99%
          All models: last known 40% (as of 14:40)

        Updated just now
        """)
        XCTAssertEqual(block(Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: now, session: 40, week: 96)), """
        Claude: last known 96% (as of 14:40) — Error
          Current session: 40%
          All models: last known 96% (as of 14:40)

        Updated just now
        """)
        XCTAssertEqual(block(Fixture.claudeFedByTheStatusLine(minutesAgo: 61, now: now)), """
        Claude: last known 99% (as of 16:39) — Error
          Current session: last known 99% (as of 16:39)
          All models: last known 40% (as of 14:40)

        Updated just now
        """)
    }

    func testNothingReportingYetIsTheLoadingLine() {
        let now = moment(day: 5, hour: 17, minute: 40)
        XCTAssertEqual(
            StatusBarController.tooltipText(snapshot: snapshot([], at: now), mode: .remaining, now: now,
                                            calendar: calendar, locale: locale),
            "Brioche — loading…"
        )
    }
}
