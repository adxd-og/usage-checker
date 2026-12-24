import XCTest
@testable import Omelette

/// The floating panel for a provider that stopped reporting. Spec
/// docs/superpowers/specs/2026-09-24-2.7.0-hardening.md § Design, Retention —
/// "Floating panel: `FloatingMiniLayout.Content` carries the retained state; the view
/// dims ring and bars to 0.55, hides the pace marker, shows the tile's chip." The strength is
/// `OMDimming.lastKnown` since the UX pass (2026-12-23 § U6, S4).
final class FloatingMiniRetainedTests: XCTestCase {
    private let readAt = Date(timeIntervalSince1970: 1_788_000_000)
    private var now: Date { readAt.addingTimeInterval(3600) }

    private var session: UsageBucket {
        Fixture.bucket(id: "five_hour", label: "Current session", percent: 37,
                       resetsAt: now.addingTimeInterval(2 * 3600), kind: .session)
    }
    private var weekly: UsageBucket {
        Fixture.bucket(id: "seven_day", label: "All models", percent: 76,
                       resetsAt: now.addingTimeInterval(3 * 86_400), kind: .weekly)
    }

    private func retained() -> ServiceSnapshot {
        Fixture.snapshot(id: "claude", buckets: [session, weekly], state: .notRunning, at: readAt)
    }

    private func live() -> ServiceSnapshot {
        Fixture.snapshot(id: "claude", buckets: [session, weekly], at: now)
    }

    func testARetainedServiceCarriesWhenItsNumbersWereTrue() {
        let content = FloatingMiniLayout.content(for: retained())
        XCTAssertEqual(content.retainedAt, readAt)
        XCTAssertEqual(content.hero?.id, "five_hour", "the numbers stay; only how they are drawn changes")
        XCTAssertEqual(content.rows.map(\.id), ["seven_day"])
    }

    func testALiveServiceCarriesNoStamp() {
        XCTAssertNil(FloatingMiniLayout.content(for: live()).retainedAt)
    }

    func testEmptyStatesCarryNoStamp() {
        XCTAssertNil(FloatingMiniLayout.content(for: nil).retainedAt)
        XCTAssertNil(FloatingMiniLayout.content(
            for: Fixture.snapshot(id: "codex", buckets: [], state: .notSignedIn, at: now)
        ).retainedAt)
    }

    func testRetainedNumbersAreDimmedToTheTilesStrength() {
        XCTAssertEqual(FloatingMiniLayout.numbersOpacity(FloatingMiniLayout.content(for: retained())), OMDimming.lastKnown)
        XCTAssertEqual(FloatingMiniLayout.numbersOpacity(FloatingMiniLayout.content(for: live())), 1)
    }

    // MARK: - A window is last known by its own reading (spec 2026-12-23 UX pass § U2, S8)

    private func fed(_ minutes: Double) -> FloatingMiniLayout.Content {
        FloatingMiniLayout.content(for: Fixture.claudeFedByTheStatusLine(minutesAgo: minutes, now: now), now: now)
    }

    private func stamp(_ content: FloatingMiniLayout.Content) -> String? {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return FloatingMiniLayout.stampText(content, now: now, calendar: utc, locale: Locale(identifier: "en_GB"))
    }

    func testEachWindowIsDimmedAndPacedByItsOwnReading() throws {
        func strengths(_ content: FloatingMiniLayout.Content) throws -> [Double] {
            ([try XCTUnwrap(content.hero)] + content.rows).map { FloatingMiniLayout.numbersOpacity(for: $0, in: content) }
        }
        XCTAssertEqual(try strengths(fed(1)), [1, OMDimming.lastKnown])
        XCTAssertEqual(try strengths(fed(61)), [OMDimming.lastKnown, OMDimming.lastKnown])
        XCTAssertEqual(try strengths(FloatingMiniLayout.content(for: live(), now: now)), [1, 1])
        XCTAssertNotNil(FloatingMiniLayout.pace(for: try XCTUnwrap(fed(1).hero), in: fed(1), now: now))
        XCTAssertNil(FloatingMiniLayout.pace(for: try XCTUnwrap(fed(1).rows.first), in: fed(1), now: now))
        XCTAssertNil(FloatingMiniLayout.pace(for: try XCTUnwrap(fed(61).hero), in: fed(61), now: now))
    }

    /// The state stands over a number kept from before the failure, a live one too; with no number the
    /// panel's own words say it.
    func testTheHeaderNamesTheStateOfAFailedProviderThatShowsANumber() {
        func shows(_ service: ServiceSnapshot, pollsNothing: Bool = false) -> Bool {
            FloatingMiniLayout.showsState(
                of: service, over: FloatingMiniLayout.content(for: service, pollsNothing: pollsNothing, now: now)
            )
        }
        let fed = Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: now)
        var carriedOver = Fixture.snapshot(id: "claude", state: .error, stateMessage: "HTTP 500", at: readAt)
        carriedOver.isCarriedOver = true
        XCTAssertTrue(shows(fed))
        XCTAssertTrue(shows(retained()))
        XCTAssertFalse(shows(live()))
        XCTAssertFalse(shows(carriedOver))
        XCTAssertFalse(shows(fed, pollsNothing: true))
    }

    /// The date beside the state is the ring's own: none over a number read a minute ago.
    func testTheHeaderDatesTheRingByItsOwnReading() {
        XCTAssertNil(stamp(fed(1)))
        XCTAssertEqual(stamp(fed(61)), "· as of 10:39")
        XCTAssertEqual(stamp(FloatingMiniLayout.content(for: retained(), now: now)), "· as of 10:40")
    }

    func testAFrozenWindowHasNoPaceMarker() throws {
        let livePace = try XCTUnwrap(
            FloatingMiniLayout.pace(for: session, in: FloatingMiniLayout.content(for: live()), now: now)
        )
        XCTAssertEqual(livePace, 0.6, accuracy: 0.000_1, "two hours left of five")
        XCTAssertNil(FloatingMiniLayout.pace(for: session, in: FloatingMiniLayout.content(for: retained()), now: now))
    }
}
