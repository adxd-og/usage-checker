import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2, the fix round: what the implementer's tests leave unpinned. The
/// window decides what is last known (S8), the reason under "Can't refresh" is the first failing
/// provider's (O24), and a pace is as old as its newest reading.
final class LimitsTruthFixVerification2Tests: XCTestCase {
    /// Far enough from the real clock that a rule which ignored the `now` it is given would differ.
    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private let locale = Locale(identifier: "en_GB")
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func tooltip(_ service: ServiceSnapshot) -> String {
        StatusBarController.tooltipText(
            snapshot: UsageSnapshot(services: [service], fetchedAt: now, isStale: false, lastError: nil),
            mode: .used, now: now, calendar: calendar, locale: locale
        )
    }

    // MARK: - The tooltip dates each window by its own reading (S8)

    /// A credit pool is nothing the status line feeds: under a heading that reads current it has to
    /// say for itself since when it has stood.
    func testTheTooltipDatesACreditPoolBesideASessionClaudeCodeFeeds() {
        let fed = Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: now)
        let claude = Fixture.snapshot(
            id: "claude", displayName: "Claude", buckets: fed.buckets + [Fixture.cloudCredits],
            state: .error, at: fed.fetchedAt
        )
        XCTAssertEqual(tooltip(claude), """
        Claude usage 99% — Error
          Current session: 99%
          All models: last known 40% (as of 19:13)
          Cloud session credits: last known $231 / $250 (as of 19:13)

        Updated just now
        """)
    }

    /// Claude Code feeds both windows at once. An hour later they share one date, and the heading
    /// gives it once.
    func testTheTooltipDoesNotRepeatOnEveryLineTheDateItsHeadingGives() {
        let readAt = now.addingTimeInterval(-61 * 60)
        let claude = Fixture.snapshot(
            id: "claude", displayName: "Claude",
            buckets: [
                Fixture.bucket(id: "five_hour", label: "Current session", percent: 99, kind: .session,
                               source: .statusLine, asOf: readAt),
                Fixture.bucket(id: "seven_day", label: "All models", percent: 40, kind: .weekly,
                               source: .statusLine, asOf: readAt),
            ],
            state: .error, at: now.addingTimeInterval(-3 * 3_600)
        )
        XCTAssertEqual(tooltip(claude), """
        Claude: last known 99% (as of 21:12) — Error
          Current session: 99%
          All models: 40%

        Updated just now
        """)
    }

    // MARK: - The floating window over dollars (S8)

    /// A failed pay-as-you-go account has no window, and its dollars are the provider's: the header
    /// names the state and dates them.
    func testTheFloatingWindowNamesTheStateOverAFailedAccountsSpend() {
        var service = Fixture.snapshot(
            id: "claude", buckets: [], weekCost: 31.7, state: .error, stateMessage: "HTTP 500",
            at: now.addingTimeInterval(-3 * 3_600)
        )
        service.isCarriedOver = true
        let content = FloatingMiniLayout.content(for: service, now: now)
        XCTAssertEqual(content.weekCost, 31.7)
        XCTAssertTrue(FloatingMiniLayout.showsState(of: service, over: content))
        XCTAssertEqual(
            FloatingMiniLayout.stampText(content, now: now, calendar: calendar, locale: locale), "· as of 19:13"
        )
    }

    // MARK: - A pace left on screen

    /// A healthy provider's prediction spans up to half an hour of readings; what ages it is the last
    /// of them. Aged by the first, it would read "not enough data" minutes after a good poll.
    func testAPaceGrowsOldFromItsNewestReadingNotItsOldest() throws {
        let readNow = Date()
        let records = Fixture.history(
            bucketID: "five_hour",
            points: [(minutesAgo: 25, percent: 50), (minutesAgo: 1, percent: 80)],
            now: readNow
        )
        let burn = try XCTUnwrap(Analytics.burnRate(records: records, bucketId: "five_hour"))
        XCTAssertFalse(burn.isStale(at: readNow), "read a minute ago")
        XCTAssertFalse(burn.isStale(at: readNow.addingTimeInterval(8 * 60)), "nine minutes")
        XCTAssertTrue(burn.isStale(at: readNow.addingTimeInterval(10 * 60)), "eleven minutes")
    }

    /// The verdict is the session's. An account with a weekly window alone has a pace for it
    /// (`DashboardState.burnBucket`) and no verdict, on the Overview and on its page.
    func testAProviderWithNoSessionWindowGetsNoVerdict() {
        let codex = Fixture.snapshot(
            id: "codex",
            buckets: [Fixture.bucket(id: "codex_weekly", percent: 60, resetsAt: now.addingTimeInterval(2 * 86_400),
                                     kind: .weekly)],
            at: now
        )
        let burn = Fixture.prediction(secondsToLimit: 1_800, bucketId: "codex_weekly", readAt: now)
        XCTAssertNil(BurnVerdict.make(burn: burn, for: codex, now: now))
        XCTAssertEqual(OverviewCopy.footer(for: codex, burn: burn, now: now).token, .secondary)
    }

    // MARK: - The reason under "Can't refresh" (O24)

    private func reason(_ states: [String: (ServiceState, String)]) async -> PollFailure? {
        let at = now
        @Sendable func answer(_ id: String) -> ServiceSnapshot {
            let said = states[id]
            return Fixture.snapshot(id: id, state: said?.0 ?? .ok, stateMessage: said?.1, at: at)
        }
        let coordinator = ProviderCoordinator(fetches: ProviderCoordinator.Fetches(
            claude: { _ in answer("claude") },
            admin: { _ in answer("anthropic-admin") },
            codex: { answer("codex") },
            antigravity: { answer("antigravity") },
            grok: { answer("grok") },
            mistral: { answer("mistral") }
        ))
        return await coordinator.snapshot(
            polled: Set(states.keys), adminKey: nil, betaHeader: "", preferAdmin: false, now: now
        ).lastError
    }

    func testWithSeveralProvidersFailingTheFirstInTheListsOrderGivesTheReason() async {
        let both = await reason(["grok": (.error, "HTTP 502"), "codex": (.error, "HTTP 500")])
        XCTAssertEqual(both, PollFailure(provider: "Codex", message: "HTTP 500"))
        let three = await reason([
            "mistral": (.error, "HTTP 503"), "claude": (.notSignedIn, "Sign in to Claude Code"),
            "codex": (.error, "HTTP 500"),
        ])
        XCTAssertEqual(three, PollFailure(provider: "Claude", message: "Sign in to Claude Code"))
    }
}
