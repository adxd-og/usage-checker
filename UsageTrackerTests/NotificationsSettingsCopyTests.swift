import XCTest
@testable import Omelette

/// Liquid-glass spec § Design → Settings, "Notifications: limits (80 / 95 steppers),
/// session timing, agent alerts (moved from Agents), quiet hours, daily summary"
/// (`Settings-Notifications.dc.html`). The ranges and choices are 2.x's.
final class NotificationsSettingsCopyTests: XCTestCase {
    private let gb = Locale(identifier: "en_GB")
    private let us = Locale(identifier: "en_US")
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// Spec 2026-12-23 UX pass § U5, S33: the hours are the Mac's own clock's, as Insights'. The
    /// AM stands after a narrow no-break space (U+202F).
    func testAnHourIsWrittenOnTheMacsClock() {
        let hours = [0, 9, 23]
        XCTAssertEqual(
            hours.map { NotificationsSettingsCopy.hour($0, calendar: utc, locale: gb) }, ["00:00", "09:00", "23:00"]
        )
        XCTAssertEqual(
            hours.map { NotificationsSettingsCopy.hour($0, calendar: utc, locale: us) },
            ["12:00\u{202F}AM", "9:00\u{202F}AM", "11:00\u{202F}PM"]
        )
    }

    func testThePickersOfferEveryHour() {
        XCTAssertEqual(NotificationsSettingsCopy.hours, Array(0..<24))
    }

    /// Spec 2026-12-23 UX pass § U2, O34: the hour is a menu on the row, so the title no longer
    /// prints it. VoiceOver reads the menu as "Daily summary at, 09:00".
    func testTheDailySummaryRowLeavesItsHourToTheMenu() {
        XCTAssertEqual(NotificationsSettingsCopy.dailySummaryTitle, "Daily summary")
        XCTAssertEqual(NotificationsSettingsCopy.dailySummaryHourLabel, "Daily summary at")
    }

    func testTheDailySummaryRowSaysWhatQuietHoursDoToItsHour() {
        func note(_ hour: Int, enabled: Bool = true) -> SettingsCaption? {
            NotificationsSettingsCopy.dailySummaryNote(
                hour: hour, quietEnabled: enabled, quietStart: 23, quietEnd: 9, calendar: utc, locale: gb
            )
        }
        XCTAssertNil(note(9))
        XCTAssertEqual(note(7), SettingsCaption(text: "Quiet hours hold it until 09:00.", token: .secondary))
        XCTAssertEqual(
            note(23), SettingsCaption(text: "Quiet hours cover the rest of the day, so it never arrives.", token: .warning)
        )
        XCTAssertNil(note(23, enabled: false))
        for stored in [30, -3] {
            XCTAssertNil(note(UsageNotifier.summaryHour(stored: stored), enabled: false), "quiet hours are off: \(stored)")
        }
    }

    /// Spec 2026-12-23 UX pass § U2, O12.
    @MainActor
    func testProviderProblemsIsOnUntilItIsSwitchedOff() {
        XCTAssertTrue(SettingsStore.Defaults.providerProblemsEnabled)
        XCTAssertEqual(NotificationsSettingsCopy.providerProblemsTitle, "Provider problems")
        XCTAssertEqual(
            NotificationsSettingsCopy.providerProblemsCaption,
            "Once, when a sign-in expires or a provider can't be read: its limits are not being watched."
        )
    }

    func testTheLeadTimesAreThe2xChoices() {
        XCTAssertEqual(NotificationsSettingsCopy.leadOptions, [
            .init(minutes: 15, label: "15 min"),
            .init(minutes: 30, label: "30 min"),
            .init(minutes: 45, label: "45 min"),
            .init(minutes: 60, label: "1 hour"),
        ])
    }

    @MainActor
    func testTheDefaultsAreChoicesThePageOffers() {
        let first = SettingsStore.Defaults.threshold80
        let final = SettingsStore.Defaults.threshold95
        XCTAssertTrue(WarningThresholds.firstRange(final: final).contains(first))
        XCTAssertTrue(WarningThresholds.finalRange(first: first).contains(final))
        XCTAssertTrue(NotificationsSettingsCopy.leadOptions.map(\.minutes).contains(SettingsStore.Defaults.paceAlertLeadMinutes))
    }

    func testTheRowsReadAsTheMockup() {
        XCTAssertEqual(NotificationsSettingsCopy.limitsHeader, "Limits")
        XCTAssertEqual(NotificationsSettingsCopy.limitsTitle, "Notify when limits get close")
        XCTAssertEqual(NotificationsSettingsCopy.firstWarningTitle, "First warning")
        XCTAssertEqual(NotificationsSettingsCopy.finalWarningTitle, "Final warning")
        XCTAssertEqual(NotificationsSettingsCopy.limitsFooter, "One notification per window when it crosses a threshold.")
        XCTAssertEqual(NotificationsSettingsCopy.timingHeader, "Timing")
        XCTAssertEqual(NotificationsSettingsCopy.paceTitle, "Warn when a limit is burning fast")
        XCTAssertEqual(NotificationsSettingsCopy.paceCaption, "Only when you'd hit the limit before the window resets.")
        XCTAssertEqual(NotificationsSettingsCopy.leadTitle, "Warn this far ahead")
        XCTAssertEqual(NotificationsSettingsCopy.resetTitle, "Tell me when a limit is about to reset or is back")
        XCTAssertEqual(NotificationsSettingsCopy.agentsHeader, "Agents")
        XCTAssertEqual(NotificationsSettingsCopy.needsYouTitle, "When an agent needs you")
        XCTAssertEqual(NotificationsSettingsCopy.bypassQuietTitle, "Even during quiet hours")
        XCTAssertEqual(NotificationsSettingsCopy.doneTitle, "When an agent finishes a turn")
        XCTAssertEqual(NotificationsSettingsCopy.quietHeader, "Quiet hours and summary")
        XCTAssertEqual(NotificationsSettingsCopy.quietTitle, "Silence notifications at night")
        XCTAssertEqual(NotificationsSettingsCopy.quietFromTitle, "From")
        XCTAssertEqual(NotificationsSettingsCopy.quietTo, "to")
        XCTAssertEqual(NotificationsSettingsCopy.quietFromLabel, "Quiet hours from")
        XCTAssertEqual(NotificationsSettingsCopy.quietToLabel, "Quiet hours to")
    }

    /// The 2.x captions the mockup cut to one line survive as hover help.
    func testThe2xCaptionsSurviveAsHelp() {
        XCTAssertTrue(NotificationsSettingsCopy.paceHelp.contains("a pace that resets in time isn't a problem"))
        XCTAssertTrue(NotificationsSettingsCopy.resetHelp.contains("last 15 minutes"))
        XCTAssertTrue(NotificationsSettingsCopy.needsYouHelp.contains("ignores quiet hours by default"))
        XCTAssertTrue(NotificationsSettingsCopy.needsYouHelp.contains("fires when an agent stops"))
        XCTAssertTrue(NotificationsSettingsCopy.doneHelp.contains("fire on every reply"))
    }

    /// Spec 2026-12-23 features 4.5 § F6: what each switch does for a session window and for a week.
    func testTheTimingRowsSayWhichLimitsTheyCover() {
        XCTAssertEqual(
            NotificationsSettingsCopy.leadCaption,
            "For a session window. A weekly limit warns once it would run out more than 12 hours before it resets."
        )
        XCTAssertTrue(NotificationsSettingsCopy.paceHelp.hasSuffix(
            "A session window is judged by its last half hour, a weekly limit by its average pace, once it is a day old and half used."
        ), NotificationsSettingsCopy.paceHelp)
        XCTAssertTrue(NotificationsSettingsCopy.resetHelp.hasSuffix(
            "A limit that ran out says once that it is back instead; a week for one model alone is named among what still stands."
        ), NotificationsSettingsCopy.resetHelp)
    }

    /// Spec 2026-12-23 features 4.5, Rules for every package: what can surprise is off by default.
    @MainActor
    func testTheMostlyUnusedWeekIsOffUntilItIsSwitchedOn() {
        XCTAssertFalse(SettingsStore.Defaults.unusedWeekAlertsEnabled)
        XCTAssertEqual(NotificationsSettingsCopy.unusedTitle, "Tell me when a week ends mostly unused")
        XCTAssertEqual(
            NotificationsSettingsCopy.unusedCaption,
            "Once, in the last day before a weekly limit resets with more than half of it left."
        )
    }

    /// Spec 2026-12-23 UX pass § U2: what the notifier does with each kind, in one sentence.
    func testTheQuietHoursHelpSaysWhichAlertsWaitAndWhichAreDropped() {
        XCTAssertEqual(
            NotificationsSettingsCopy.quietHelp,
            "Limit warnings, timing alerts, provider problems and the daily summary wait until quiet hours end "
                + "and are sent then if they still apply; agent alerts are dropped, except \"needs you\" while "
                + "\"Even during quiet hours\" is on."
        )
    }

    /// Spec 2026-12-23 features 4.5 § F5: two more banners live under this switch.
    func testTheNeedsYouSwitchNamesTheErrorAndTheLimitThatIsBack() {
        XCTAssertTrue(
            NotificationsSettingsCopy.needsYouHelp.hasSuffix(
                "The same switch, and the same way through quiet hours, covers a turn that stopped on an error and a usage limit that is back while Claude Code waits for Enter."
            ),
            NotificationsSettingsCopy.needsYouHelp
        )
    }
}
