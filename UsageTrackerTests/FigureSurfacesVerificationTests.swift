import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U5 (words and figures), S32 and S33, and the plan's rulings on
/// rounding and on "$–": a figure reads the same on the surfaces that build a line of their own.
final class FigureSurfacesVerificationTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let locale = Locale(identifier: "en_GB")

    private func moment(day: Int, hour: Int, minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))!
    }

    func testAnAgentsCPUFigurePastTheHighestPercentReadsCapped() {
        XCTAssertEqual(AgentResourceCopy.cpuText(perCore: 9_999, scale: .perCore, cores: 10), "9999%")
        XCTAssertEqual(AgentResourceCopy.cpuText(perCore: 12_345, scale: .perCore, cores: 10), "9999%+")
    }

    func testTheQuotaCalendarsPeakFiguresRoundAHalfAwayFromZero() {
        let now = moment(day: 6, hour: 12, minute: 0)
        let records = Fixture.quotaHistory(points: [
            (at: moment(day: 5, hour: 12, minute: 0), percents: ["five_hour": 72.5]),
            (at: now, percents: ["five_hour": 72.5]),
        ])
        let grid = GridCache.build(
            records: records,
            buckets: [QuotaBucketInfo(id: "five_hour", label: "Session", isCore: true, isLive: true)],
            weeks: 4, now: now, calendar: calendar
        )
        XCTAssertEqual(grid.stats.map(\.label), ["Days at capacity", "Average daily peak", "Busiest day"])
        XCTAssertEqual(grid.stats[1].value, "73%")
        XCTAssertEqual(grid.stats[2].value, "73%")
    }

    func testTheTooltipGroupsAWindowlessAccountsLastKnownSpendAndItsSevenDays() throws {
        let readAt = moment(day: 5, hour: 14, minute: 5)
        let now = moment(day: 5, hour: 17, minute: 40)
        let good = Fixture.snapshot(id: "claude", displayName: "Claude", plan: "Claude Enterprise",
                                    buckets: [], weekCost: 1_234.5, at: readAt)
        let failed = Fixture.snapshot(id: "claude", displayName: "Claude", plan: nil, buckets: [],
                                      state: .error, stateMessage: "500: internal error", at: now)
        let merged = AppState.retainingLastGoodServices(
            previous: UsageSnapshot(services: [good], fetchedAt: readAt, isStale: false, lastError: nil),
            next: UsageSnapshot(services: [failed], fetchedAt: now, isStale: false, lastError: nil),
            stored: [:]
        )
        XCTAssertTrue(try XCTUnwrap(merged.services.first).isRetained)

        let lines = StatusBarController.tooltipText(snapshot: merged, now: now, calendar: calendar, locale: locale)
            .components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "Claude: last known API-equivalent spend $1,234.50 (as of 14:05) — Error")
        XCTAssertTrue(lines.contains("  Last 7 days: $1,234.50 (API-equivalent)"), "\(lines)")
    }

    /// The plan's table of what the CLI prints differently: a pool on half a dollar reads up, and
    /// the used figure is grouped like the limit beside it.
    func testTheTerminalRoundsACreditPoolsHalfDollarUpAndGroupsWhatIsUsed() {
        func line(used: Double, limit: Double) -> String {
            let pool = StatusSnapshot.Window(id: "iguana_necktie", label: "Cloud session credits", percent: 50,
                                             kind: "other", usedDollars: used, limitDollars: limit)
            return StatusText.windowText(pool, now: moment(day: 5, hour: 12, minute: 0),
                                         calendar: calendar, locale: locale)
        }
        XCTAssertEqual(line(used: 230.5, limit: 250), "Cloud session credits $231 used of $250")
        XCTAssertEqual(line(used: 1_234.5, limit: 5_000), "Cloud session credits $1,235 used of $5,000")
    }

    /// Ruling 29: a figure of a quadrillion dollars or more is no amount of money.
    func testADollarFigureIsADashFromAQuadrillionAndAFigureJustBelowIt() {
        XCTAssertEqual(MoneyCopy.cents(1e15), "$–")
        XCTAssertEqual(MoneyCopy.cents(-1e15), "$–")
        XCTAssertEqual(MoneyCopy.cents(999_999_999_999_999), "$999,999,999,999,999")
    }
}
