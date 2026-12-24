import XCTest
@testable import Omelette

/// VoiceOver can't see that a tile is dimmed, so the label has to say it.
final class OMProviderTileTextTests: XCTestCase {
    private let hero = Fixture.bucket(id: "antigravity_gemini", label: "Gemini models", percent: 62)

    func testALiveTileReadsAsItAlwaysDid() {
        let service = Fixture.snapshot(id: "claude", displayName: "Claude",
                                       buckets: [Fixture.bucket(id: "seven_day", label: "All models", percent: 55)])
        XCTAssertEqual(
            OMProviderTile.accessibilityText(for: service, hero: service.buckets.first),
            "Claude, All models 55 percent used"
        )
    }

    func testARetainedTileSaysTheNumbersAreLastKnown() {
        let service = Fixture.snapshot(id: "antigravity", displayName: "Antigravity",
                                       buckets: [hero], state: .notRunning,
                                       stateMessage: "Antigravity isn't running", at: SessionFixture.now)
        XCTAssertEqual(
            OMProviderTile.accessibilityText(for: service, hero: hero, now: SessionFixture.now,
                                             calendar: SessionFixture.calendar, locale: SessionFixture.locale),
            "Antigravity, Gemini models 62 percent used, last known 11:20, Not running"
        )
    }

    func testARetainedTileOfAnOpenAppSaysItNeedsAgy() {
        let service = Fixture.snapshot(id: "antigravity", displayName: "Antigravity",
                                       buckets: [hero], state: .unavailable, at: SessionFixture.now)
        XCTAssertEqual(
            OMProviderTile.accessibilityText(for: service, hero: hero, now: SessionFixture.now,
                                             calendar: SessionFixture.calendar, locale: SessionFixture.locale),
            "Antigravity, Gemini models 62 percent used, last known 11:20, Needs agy"
        )
    }

    func testATileWithNothingToShowIsJustItsState() {
        let service = Fixture.snapshot(id: "codex", displayName: "Codex", buckets: [], state: .notSignedIn)
        XCTAssertEqual(OMProviderTile.accessibilityText(for: service, hero: nil), "Codex, Sign in needed")
    }

    /// Spec 2026-12-23 UX pass § U6, S2: "a healthy account without windows speaks its spend headline".
    /// It read "Claude, No data" beside "Last 7 days $12.30". A closed one's title is dated, and so is
    /// its sentence.
    func testAnAccountWithoutWindowsSpeaksItsSpend() {
        let healthy = Fixture.snapshot(id: "claude", displayName: "Claude", weekCost: 12.3)
        XCTAssertEqual(OMProviderTile.accessibilityText(for: healthy, hero: nil), "Claude, Last 7 days $12.30")

        var closed = Fixture.snapshot(
            id: "claude", displayName: "Claude", weekCost: 12.3, state: .error, at: SessionFixture.now
        )
        closed.isCarriedOver = true
        XCTAssertEqual(
            OMProviderTile.accessibilityText(
                for: closed, hero: nil, now: SessionFixture.now.addingTimeInterval(3_600),
                calendar: SessionFixture.calendar, locale: SessionFixture.locale
            ),
            "Claude, Last 7 days $12.30, last known 11:20, Error"
        )
    }

    func testAnAccountWithNothingAtAllStillSaysItHasNoData() {
        let empty = Fixture.snapshot(id: "mistral", displayName: "Mistral")
        XCTAssertEqual(OMProviderTile.accessibilityText(for: empty, hero: nil), "Mistral, No data")
    }
}
