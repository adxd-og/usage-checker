import XCTest
@testable import Omelette

/// The menu bar has room for a bar and two digits. Everything else it has to say
/// goes in this line — the status item's tooltip and VoiceOver read it.
final class MenuBarLabelTextTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let locale = Locale(identifier: "en_GB")

    private func moment(day: Int, hour: Int, minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))!
    }

    func testALiveProviderKeepsThePlainWording() {
        let service = Fixture.snapshot(
            id: "claude", displayName: "Claude",
            buckets: [Fixture.bucket(id: "seven_day", percent: 62.4, kind: .weekly)]
        )
        XCTAssertEqual(
            MenuBarLabel.text(for: service, now: moment(day: 5, hour: 17, minute: 40),
                              calendar: calendar, locale: locale),
            "Claude usage 62%"
        )
    }

    func testARetainedProviderSaysWhenAndWhy() {
        let service = Fixture.snapshot(
            id: "antigravity", displayName: "Antigravity",
            buckets: [Fixture.bucket(id: "antigravity_gemini", percent: 62, kind: .weekly)],
            state: .notRunning,
            stateMessage: "Antigravity isn't running",
            at: moment(day: 5, hour: 14, minute: 5)
        )
        XCTAssertEqual(
            MenuBarLabel.text(for: service, now: moment(day: 5, hour: 17, minute: 40),
                              calendar: calendar, locale: locale),
            "Antigravity: last known 62% (as of 14:05) — Not running"
        )
    }

    func testAnOpenAppThatCannotBeReadSaysWhatItNeeds() {
        let service = Fixture.snapshot(
            id: "antigravity", displayName: "Antigravity",
            buckets: [Fixture.bucket(id: "antigravity_gemini", percent: 62, kind: .weekly)],
            state: .unavailable,
            at: moment(day: 5, hour: 14, minute: 5)
        )
        XCTAssertEqual(
            MenuBarLabel.text(for: service, now: moment(day: 5, hour: 17, minute: 40),
                              calendar: calendar, locale: locale),
            "Antigravity: last known 62% (as of 14:05) — Needs agy"
        )
    }

    func testYesterdaysReadingCarriesItsDay() {
        let service = Fixture.snapshot(
            id: "antigravity", displayName: "Antigravity",
            buckets: [Fixture.bucket(id: "antigravity_gemini", percent: 62, kind: .weekly)],
            state: .notRunning,
            at: moment(day: 5, hour: 14, minute: 5)
        )
        let text = MenuBarLabel.text(for: service, now: moment(day: 6, hour: 9, minute: 0),
                                     calendar: calendar, locale: locale)
        XCTAssertTrue(text.contains("(as of "), text)
        XCTAssertFalse(text.contains("(as of 14:05)"), "a stamp with no day is a lie about yesterday: \(text)")
    }

    /// Spec 2026-12-23 UX pass § U2, O31: the pulse is the menu bar's "near the limit". A frozen
    /// reading isn't climbing, and Reduce Motion keeps it still.
    func testThePulseStartsAtTheFinalWarningAndOnlyForALiveReading() {
        func pulses(_ used: Double, finalWarning: Double = 95, isRetained: Bool = false, reduceMotion: Bool = false) -> Bool {
            MenuBarLabel.pulses(used: used, finalWarning: finalWarning, isRetained: isRetained, reduceMotion: reduceMotion)
        }
        XCTAssertTrue(pulses(95))
        XCTAssertTrue(pulses(94.6))
        XCTAssertTrue(pulses(94.5), "the figure beside the bar says 95")
        XCTAssertFalse(pulses(94.4))
        XCTAssertTrue(pulses(85, finalWarning: 85))
        XCTAssertFalse(pulses(96, finalWarning: 97))
        XCTAssertFalse(pulses(99, isRetained: true))
        XCTAssertFalse(pulses(99, reduceMotion: true))
    }

    // MARK: - A number is last known by its own window (spec 2026-12-23 UX pass § U2, S8)

    private var evening: Date { moment(day: 5, hour: 17, minute: 40) }

    private func text(_ service: ServiceSnapshot, mode: PercentDisplay.Mode = .used) -> String {
        MenuBarLabel.text(for: service, mode: mode, now: evening, calendar: calendar, locale: locale)
    }

    func testAWindowClaudeCodeFeedsReadsLiveBesideTheFailedProvidersState() {
        let claude = Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: evening)
        XCTAssertEqual(text(claude), "Claude usage 99% — Error")
        XCTAssertEqual(text(claude, mode: .remaining), "Claude 1% left — Error")
        XCTAssertEqual(
            text(Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: evening, session: 40, week: 96)),
            "Claude: last known 96% (as of 14:40) — Error", "the week leads, and it was not fed"
        )
        XCTAssertEqual(
            text(Fixture.claudeFedByTheStatusLine(minutesAgo: 61, now: evening)),
            "Claude: last known 99% (as of 16:39) — Error", "an hour old, and dated by its own reading"
        )
    }

    func testThePillPulsesAndKeepsItsStrengthForACurrentWindowOfAFailedProvider() {
        func isLastKnown(_ service: ServiceSnapshot) -> Bool {
            MenuBarLabel.isLastKnown(service, now: evening)
        }
        func pulses(_ service: ServiceSnapshot) -> Bool {
            MenuBarLabel.pulses(
                used: service.headlinePercent, finalWarning: 95, isRetained: isLastKnown(service), reduceMotion: false
            )
        }
        let fed = Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: evening)
        XCTAssertFalse(isLastKnown(fed))
        XCTAssertTrue(pulses(fed))
        let weekLeads = Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: evening, session: 40, week: 96)
        XCTAssertTrue(isLastKnown(weekLeads))
        XCTAssertFalse(pulses(weekLeads))
        XCTAssertFalse(pulses(Fixture.claudeFedByTheStatusLine(minutesAgo: 61, now: evening)))
    }

    /// Spec 2026-12-23 UX pass § U6, S4: one dimming, however many reasons there are for it.
    func testALastKnownPillIsDimmedOnce() {
        XCTAssertEqual(MenuBarLabel.strength(isLastKnown: false, isStale: false), 1)
        XCTAssertEqual(MenuBarLabel.strength(isLastKnown: true, isStale: false), OMDimming.lastKnown)
        XCTAssertEqual(MenuBarLabel.strength(isLastKnown: false, isStale: true), OMDimming.lastKnown)
        XCTAssertEqual(MenuBarLabel.strength(isLastKnown: true, isStale: true), OMDimming.lastKnown)
    }

    /// A live number wears its bar's tone, as an ink that can be read. A last-known one is plain text:
    /// a warning dimmed is too faint, and yesterday's 96% warns of nothing.
    func testALiveNumberWearsItsToneAndALastKnownOneIsPlainText() {
        XCTAssertEqual(MenuBarLabel.numberToken(used: 40, isLastKnown: false), .okText)
        XCTAssertEqual(MenuBarLabel.numberToken(used: 75, isLastKnown: false), .warningText)
        XCTAssertEqual(MenuBarLabel.numberToken(used: 96, isLastKnown: false), .criticalText)
        for used in [40.0, 75, 96] {
            XCTAssertEqual(MenuBarLabel.numberToken(used: used, isLastKnown: true), .text)
        }
    }

    /// With every provider failing every number is last known; not beside one that is current.
    func testTheLabelFadesOnlyWhileNoNumberOnItIsCurrent() {
        func fades(_ shown: [ServiceSnapshot], isStale: Bool = true) -> Bool {
            MenuBarLabel.isStale(
                UsageSnapshot(services: shown, fetchedAt: evening, isStale: isStale, lastError: nil),
                shown: shown, now: evening
            )
        }
        let closed = Fixture.snapshot(
            id: "antigravity", buckets: [Fixture.bucket(id: "antigravity_gemini", percent: 62, kind: .weekly)],
            state: .notRunning, at: evening.addingTimeInterval(-3_600)
        )
        XCTAssertFalse(fades([Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: evening), closed]))
        XCTAssertTrue(fades([Fixture.claudeFedByTheStatusLine(minutesAgo: 61, now: evening), closed]))
        XCTAssertTrue(fades([closed]))
        XCTAssertFalse(fades([closed], isStale: false), "another provider answers")
        // Spend a signed-out provider still counts locally is not a window: as before.
        XCTAssertTrue(fades([Fixture.snapshot(id: "grok", weekCost: 6.4, state: .notSignedIn, at: evening)]))
    }

    /// The window that decides is the one whose number the pill shows.
    func testTheMenuBarsNumberIsTheMostConstrainedWindows() {
        let extra = ExtraUsage(isEnabled: true, monthlyLimit: 100, usedCredits: 97, utilization: 97)
        let session = Fixture.bucket(id: "five_hour", percent: 40, kind: .session)
        let opus = Fixture.bucket(id: "seven_day_opus", percent: 98, kind: .modelSpecific)
        for service in [
            Fixture.snapshot(buckets: [session, opus]), Fixture.snapshot(buckets: [opus]),
            Fixture.snapshot(buckets: [session], extraUsage: extra), Fixture.snapshot(buckets: [], extraUsage: extra),
            Fixture.snapshot(buckets: [Fixture.cloudCredits]), Fixture.snapshot(buckets: [Fixture.cloudCredits, session]),
        ] {
            XCTAssertEqual(WindowRanking.heroBucket(for: service)?.clampedPercent, service.headlinePercent)
        }
    }

    // MARK: - The spend pill's dollars (spec 2026-12-23 backlog closure § P3, A)

    func testTheSpendPillPrintsTenthsBelowAHundredAndWholeDollarsFromThere() {
        XCTAssertEqual(MenuBarLabel.costPillFigure(0), "$0.0")
        XCTAssertEqual(MenuBarLabel.costPillFigure(15.64), "$15.6")
        XCTAssertEqual(MenuBarLabel.costPillFigure(100), "$100")
        XCTAssertEqual(MenuBarLabel.costPillFigure(250.6), "$251")
        XCTAssertEqual(MenuBarLabel.costPillFigure(10_000_000), "$10,000,000")
    }

    /// Spec 2026-12-23 UX pass § U5, S33.
    func testVoiceOverHearsTheSpendGroupedAsThePillShowsIt() {
        let service = Fixture.snapshot(id: "anthropic-admin", displayName: "Claude Org", weekCost: 1_234.4)
        XCTAssertEqual(MenuBarLabel.costPillFigure(1_234.4), "$1,234")
        XCTAssertEqual(
            MenuBarLabel.costPillText(for: service, weekCost: 1_234.4), "Claude Org spend 1,234 dollars this week"
        )
    }

    func testDollarsNoIntegerHoldsPrintADash() {
        let service = Fixture.snapshot(id: "anthropic-admin", displayName: "Claude Org", weekCost: 31.7)
        for cost in [1e19, 1e308, .infinity, -.infinity, .nan] as [Double] {
            XCTAssertEqual(MenuBarLabel.costPillFigure(cost), "$–", "\(cost)")
            XCTAssertEqual(
                MenuBarLabel.costPillText(for: service, weekCost: cost), "Claude Org spend – dollars this week", "\(cost)"
            )
        }
        XCTAssertEqual(MenuBarLabel.costPillText(for: service, weekCost: 31.7), "Claude Org spend 32 dollars this week")
    }
}
