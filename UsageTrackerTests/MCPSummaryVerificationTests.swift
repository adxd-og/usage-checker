import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P3, Rules: "A check that drops or clamps a value leaves
/// ordinary input byte for byte what it was", and A: the MCP advice prints through the new
/// percent rule. Its two verdicts turn on the whole number the sentence prints.
final class MCPSummaryVerificationTests: XCTestCase {
    /// 2026-09-06 11:20:00 UTC, a Sunday.
    private let now = Date(timeIntervalSince1970: 1_788_693_600)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }

    private func advice(_ percent: Double) -> String {
        MCPSummary.advice(
            for: StatusSnapshot(
                version: 1, updatedAt: now,
                services: [StatusSnapshot.Service(
                    id: "claude", name: "Claude", state: "ok", retained: false, retainedAt: nil,
                    plan: nil,
                    windows: [StatusSnapshot.Window(id: "five_hour", label: "Session", percent: percent, kind: "session")],
                    todayCost: nil, weekCost: nil, todayTokens: nil, apiEquivalent: nil
                )],
                agents: .none
            ),
            now: now, calendar: calendar, locale: Locale(identifier: "en_GB")
        )
    }

    func testTheVerdictTurnsOnTheWholePercentTheSentencePrints() {
        let wait = " — heavy work should wait for the reset or move to a cheaper model."
        let plan = " — plan the next stretch of work around it."
        let room = ", so there is room to work."

        for (percent, printed, verdict) in [
            (90.0, "90", wait), (89.5, "90", wait), (89.4, "89", plan),
            (75.0, "75", plan), (74.5, "75", plan), (74.4, "74", room),
        ] {
            XCTAssertEqual(advice(percent), "Claude's session window is \(printed)% used\(verdict)", "\(percent)")
        }
    }
}
