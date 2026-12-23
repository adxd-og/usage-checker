import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P3, The intake: what a provider's server said is checked
/// once, where it enters the app. A number, a date or a name that cannot be shown is dropped or
/// replaced; everything a provider really sends passes as it was.
final class ServerReadingRulesTests: XCTestCase {
    /// 2026-09-06 11:20:00 UTC, a Sunday.
    private let now = Date(timeIntervalSince1970: 1_788_693_600)

    private func checked(_ service: ServiceSnapshot) -> ServiceSnapshot {
        ServerReadingRules.checked(service, now: now)
    }

    /// One bucket through the check, alone in a Codex service; nil when it was dropped.
    private func checked(_ bucket: UsageBucket) -> UsageBucket? {
        checked(Fixture.snapshot(id: "codex", buckets: [bucket], at: now)).buckets.first
    }

    // MARK: - A: numbers

    /// Every field a service and a window can carry, at values providers really send.
    func testAHealthyServicePassesUnchanged() {
        let service = ServiceSnapshot(
            id: "claude", displayName: "Claude", icon: "sparkles", plan: "Claude Max 20x",
            accountLabel: "someone@example.com",
            buckets: [
                Fixture.bucket(
                    id: "five_hour", label: "Current session", percent: 42.5,
                    resetsAt: now.addingTimeInterval(3600), kind: .session,
                    source: .statusLine, asOf: now.addingTimeInterval(-60)
                ),
                Fixture.bucket(
                    id: "mistral_vibe", label: "Vibe", percent: 5.96,
                    resetsAt: now.addingTimeInterval(20 * 86_400), kind: .weekly, windowLength: 30 * 86_400,
                    allowance: CreditPool(usedDollars: 17.88, limitDollars: 300)
                ),
                Fixture.cloudCredits,
                Fixture.bucket(id: "seven_day_opus", label: "Opus only", percent: 104, kind: .modelSpecific),
            ],
            extraUsage: ExtraUsage(isEnabled: true, monthlyLimit: 50, usedCredits: 5, utilization: 10),
            weekCost: 31.7, state: .error, stateMessage: "Rate limited by usage API",
            fetchedAt: now.addingTimeInterval(-60), retryAfter: 120, isCarriedOver: true, signedOutReason: .expired
        )
        XCTAssertEqual(checked(service), service)
    }

    func testAWindowWhosePercentIsNoNumberIsDroppedAndTheOthersStay() {
        for percent in [Double.infinity, -.infinity, .nan] {
            let service = Fixture.snapshot(
                id: "claude",
                buckets: [
                    Fixture.bucket(id: "five_hour", percent: percent, kind: .session),
                    Fixture.bucket(id: "seven_day", percent: 18, kind: .weekly),
                ],
                at: now
            )
            XCTAssertEqual(checked(service).buckets.map(\.id), ["seven_day"], "\(percent)")
        }
    }

    func testAFinitePercentStaysAsItWasSent() {
        for percent in [104, 0, -3, 99.999, 1e308] as [Double] {
            XCTAssertEqual(checked(Fixture.bucket(id: "codex_weekly", percent: percent))?.utilization, percent)
        }
    }

    func testAWindowLengthOutsideAMinuteToAYearIsNoLength() {
        let year: TimeInterval = 366 * 24 * 3600
        for length in [60, 18_000, 30 * 86_400, year] as [TimeInterval] {
            XCTAssertEqual(checked(Fixture.bucket(id: "w", windowLength: length))?.windowLength, length)
        }
        for length in [59, 0, -60, year + 1, 1e13, .infinity, .nan] as [TimeInterval] {
            let bucket = checked(Fixture.bucket(id: "w", windowLength: length))
            XCTAssertNotNil(bucket, "\(length): the window itself stays")
            XCTAssertNil(bucket?.windowLength, "\(length)")
        }
    }

    func testAWindowWithoutItsLengthRunsAsLongAsItsKind() {
        let week: TimeInterval = 7 * 24 * 3600
        let expected: [(kind: BucketKind, length: TimeInterval?)] = [
            (.session, 5 * 3600), (.weekly, week), (.modelSpecific, week), (.other, nil),
        ]
        for one in expected {
            let bucket = checked(Fixture.bucket(id: "codex_window", kind: one.kind, windowLength: 1e13))
            XCTAssertEqual(bucket?.windowDuration, one.length, "\(one.kind)")
        }
    }

    /// The one crash of the class: every poll cuts Codex's window into half-hour bins, and
    /// 1e13 seconds asked for 5.6 billion of them.
    func testACodexWeekOfAnAbsurdLengthIsCutIntoAWeeksBins() throws {
        let bucket = try XCTUnwrap(checked(Fixture.bucket(
            id: "codex_weekly", label: "Weekly", percent: 30, resetsAt: now, kind: .weekly, windowLength: 1e13
        )))
        let window = try XCTUnwrap(LimitShareRules.currentWindow(of: bucket, now: now))
        XCTAssertEqual(LimitShareRules.binCount(of: window), 336)
        XCTAssertEqual(LimitShareRules.bins(of: window, readings: []).count, 336)
    }

    func testAWeekCostThatIsNoNumberOrPastTenMillionDollarsIsDropped() {
        for cost in [0, 31.7, 10_000_000] as [Double] {
            XCTAssertEqual(checked(Fixture.snapshot(weekCost: cost, at: now)).weekCost, cost)
        }
        for cost in [10_000_001, 1e308, .infinity, -.infinity, .nan] as [Double] {
            XCTAssertNil(checked(Fixture.snapshot(weekCost: cost, at: now)).weekCost, "\(cost)")
        }
        XCTAssertNil(checked(Fixture.snapshot(weekCost: nil, at: now)).weekCost)
    }

    /// A held answer goes through the coordinator again and a merged service through the merge
    /// again; the second time must leave it equal, or every re-merge would redraw the app.
    func testCheckingTwiceChangesNothingMore() {
        let broken = Fixture.snapshot(
            id: "codex", plan: "\u{202E}Codex Pro ", accountLabel: "\u{200B}",
            buckets: [
                Fixture.bucket(id: "codex_session", percent: .infinity, kind: .session),
                Fixture.bucket(
                    id: "codex_weekly", label: String(repeating: "x", count: 63) + " y", percent: 1e308,
                    resetsAt: Date(timeIntervalSince1970: 1e19), kind: .weekly, windowLength: 1e13
                ),
                Fixture.bucket(id: "codex_extra", label: "\u{1B}", percent: 5, resetsAt: Date(timeIntervalSince1970: 0)),
            ],
            weekCost: 1e9, at: now
        )
        let once = checked(broken)
        XCTAssertEqual(checked(once), once)
    }

    // MARK: - B: resets

    func testAResetNoWindowCanHaveIsNoReset() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let lastOf1999 = try XCTUnwrap(utc.date(from: DateComponents(year: 1999, month: 12, day: 31)))
        let firstOf2000 = try XCTUnwrap(utc.date(from: DateComponents(year: 2000, month: 1, day: 1)))
        let in100Years = try XCTUnwrap(utc.date(byAdding: .year, value: 100, to: now))
        let in101Years = try XCTUnwrap(utc.date(byAdding: .year, value: 101, to: now))
        let yesterday = now.addingTimeInterval(-86_400)

        for kept in [firstOf2000, yesterday, now, now.addingTimeInterval(3600), in100Years, .distantFuture] {
            XCTAssertEqual(checked(Fixture.bucket(id: "w", resetsAt: kept))?.resetsAt, kept, "\(kept)")
        }
        XCTAssertEqual(
            checked(Fixture.bucket(id: "w", resetsAt: Date(timeIntervalSince1970: 0)))?.resetsAt, .distantFuture,
            "CodexBarCore makes 1970 of a reset_at of 0"
        )
        for none in [lastOf1999, in101Years] {
            XCTAssertEqual(checked(Fixture.bucket(id: "w", resetsAt: none))?.resetsAt, .distantFuture, "\(none)")
        }
        for seconds in [1e19, -1e19, 1e300, -1e300] {
            let bucket = checked(Fixture.bucket(id: "w", resetsAt: Date(timeIntervalSince1970: seconds)))
            XCTAssertEqual(bucket?.resetsAt, .distantFuture, "\(seconds)")
        }
    }

    /// `status.json` read back as the CLI reads it. Foundation writes a date far in the past as
    /// `-4712-01-01T12:00:00Z`, which its own decoder refuses, and every provider with it.
    func testTheStatusFileIsReadBackWholeWhateverAResetWas() throws {
        let claude = checked(Fixture.snapshot(
            id: "claude",
            buckets: [Fixture.bucket(id: "seven_day", percent: 18, resetsAt: now.addingTimeInterval(3600), kind: .weekly)],
            at: now
        ))
        for seconds in [0, 1e19, -1e19, 1e300, -1e300] as [TimeInterval] {
            let codex = checked(Fixture.snapshot(
                id: "codex",
                buckets: [Fixture.bucket(
                    id: "codex_weekly", label: "Weekly", percent: 30,
                    resetsAt: Date(timeIntervalSince1970: seconds), kind: .weekly
                )],
                at: now
            ))
            let written = try StatusFile.encoder.encode(
                StatusFileWriter.build(services: [claude, codex], costs: [:], agents: .none, now: now)
            )

            let read = try StatusFile.decoder.decode(StatusSnapshot.self, from: written)

            XCTAssertEqual(read.services.map(\.id), ["claude", "codex"], "\(seconds)")
            XCTAssertEqual(read.services.first?.windows.first?.resetsAt, now.addingTimeInterval(3600), "\(seconds)")
            XCTAssertEqual(read.services.last?.windows.map(\.percent), [30], "\(seconds)")
            XCTAssertNil(read.services.last?.windows.first?.resetsAt, "\(seconds)")
        }
    }
}
