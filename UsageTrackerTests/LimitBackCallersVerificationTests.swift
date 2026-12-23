import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: "Usage limit · back 14:00" when a Claude window stands at
/// 100% with a reset time. The rule is one; the app hands it a snapshot's windows and the MCP
/// server the file's, and both must say which window is which.
final class LimitBackCallersVerificationTests: XCTestCase {
    /// 2027-01-15 08:00 UTC, on the minute.
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let locale = Locale(identifier: "en_GB")
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = locale
        return c
    }

    private func soon(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }

    private func appReset(_ buckets: [UsageBucket]) -> Date? {
        AppState.claudeLimitReset(
            in: UsageSnapshot(
                services: [Fixture.snapshot(id: "claude", buckets: buckets, at: now)],
                fetchedAt: now, isStale: false, lastError: nil
            ),
            now: now
        )
    }

    private func sentence(_ windows: [StatusSnapshot.Window]) -> String {
        let session = StatusSnapshot.Session(
            id: "claude:a", project: "Orion", state: "idle", activity: nil, reason: "limit"
        )
        return MCPSummary.agents(
            snapshot: StatusSnapshot(
                version: StatusSnapshot.currentVersion, updatedAt: now,
                services: [StatusSnapshot.Service(
                    id: "claude", name: "Claude", state: "ok", retained: false, retainedAt: nil, plan: nil,
                    windows: windows, todayCost: nil, weekCost: nil, apiEquivalent: nil
                )],
                agents: StatusSnapshot.Agents(needsYou: 0, working: 0, sessions: [session])
            ),
            now: now, calendar: calendar, locale: locale
        )
    }

    /// The session's window decides over a model's own, however late that one resets.
    func testBothCallersSayWhichWindowIsTheSessionsAndWhichAModels() {
        XCTAssertEqual(appReset([
            Fixture.bucket(id: "seven_day_opus", label: "Opus", percent: 100, resetsAt: soon(1_000), kind: .modelSpecific),
            Fixture.bucket(id: "five_hour", label: "Session", percent: 100, resetsAt: soon(100), kind: .session),
        ]), soon(100))

        let text = sentence([
            StatusSnapshot.Window(id: "seven_day_opus", label: "Opus", percent: 100, resetsAt: soon(1_000), kind: "modelSpecific"),
            StatusSnapshot.Window(id: "five_hour", label: "Session", percent: 100, resetsAt: soon(100), kind: "session"),
        ])
        XCTAssertTrue(text.contains("Orion — idle: usage limit, back 9:40."), text)
    }

    /// A used-up credit pool or promotion stops nothing, so it names no hour.
    func testNeitherCallerTakesAUsedUpPoolForALimit() {
        XCTAssertNil(appReset([
            Fixture.bucket(
                id: "credits", label: "Credits", percent: 100, resetsAt: soon(100), kind: .other,
                credit: CreditPool(usedDollars: 10, limitDollars: 10)
            ),
        ]))
        XCTAssertNil(appReset([
            Fixture.bucket(id: "seven_day_promotional", label: "Promotional", percent: 100, resetsAt: soon(100), kind: .weekly),
        ]))

        for pool in [
            StatusSnapshot.Window(
                id: "credits", label: "Credits", percent: 100, resetsAt: soon(100), kind: "other",
                usedDollars: 10, limitDollars: 10
            ),
            StatusSnapshot.Window(id: "seven_day_promotional", label: "Promotional", percent: 100, resetsAt: soon(100), kind: "weekly"),
        ] {
            let text = sentence([pool])
            XCTAssertTrue(text.contains("Orion — idle: rate limited."), text)
        }
    }
}
