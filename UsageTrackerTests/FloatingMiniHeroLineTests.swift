import XCTest
@testable import Omelette

/// The line under the floating window's hero name (4.5 fix list, 47): the time left while the window
/// is current, and the tile's words with their date once its number is last known.
final class FloatingMiniHeroLineTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_788_003_600)          // 11:40 UTC
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let locale = Locale(identifier: "en_GB")

    private func session(resetsIn seconds: TimeInterval) -> UsageBucket {
        Fixture.bucket(id: "five_hour", label: "Current session", percent: 37,
                       resetsAt: now.addingTimeInterval(seconds), kind: .session)
    }

    /// The line for the hero the window itself picks.
    private func line(_ service: ServiceSnapshot) throws -> String? {
        let hero = try XCTUnwrap(FloatingMiniLayout.content(for: service, now: now).hero)
        return FloatingMiniLayout.heroLine(for: service, hero: hero, now: now, calendar: utc, locale: locale)
    }

    private func closed(resetsIn seconds: TimeInterval) -> ServiceSnapshot {
        Fixture.snapshot(id: "antigravity", buckets: [session(resetsIn: seconds)], state: .notRunning,
                         at: now.addingTimeInterval(-3_600))
    }

    func testALiveHeroCountsDown() throws {
        XCTAssertEqual(try line(Fixture.snapshot(buckets: [session(resetsIn: 2 * 3_600)], at: now)), "2h left")
    }

    func testALiveHeroThatNeverResetsHasNoLine() throws {
        XCTAssertNil(try line(Fixture.snapshot(buckets: [Fixture.bucket(id: "budget", percent: 10)], at: now)))
    }

    func testALastKnownHeroWhoseResetHasPassedIsDatedInTheTilesWords() throws {
        let service = closed(resetsIn: -600)
        XCTAssertEqual(try line(service), "Last known 10:40")

        let tile = OMProviderTile.heroCaption(
            for: service, hero: try XCTUnwrap(service.buckets.first), now: now, calendar: utc, locale: locale
        )
        XCTAssertEqual(try line(service), "\(tile.title) \(try XCTUnwrap(tile.value))")
    }

    /// Its number is old whether or not the reset has come.
    func testALastKnownHeroWhoseResetIsAheadIsDatedToo() throws {
        XCTAssertEqual(try line(closed(resetsIn: 2 * 3_600)), "Last known 10:40")
    }

    /// One window is last known by its own reading, not by its provider's state.
    func testAWindowTheStatusLineFedAMinuteAgoCountsDownUnderAFailedProvider() throws {
        XCTAssertEqual(try line(Fixture.claudeFedByTheStatusLine(minutesAgo: 1, now: now)), "1h 40m left")
        XCTAssertEqual(try line(Fixture.claudeFedByTheStatusLine(minutesAgo: 61, now: now)), "Last known 10:39")
    }
}
