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
