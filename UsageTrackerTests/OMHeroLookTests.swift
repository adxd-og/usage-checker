import XCTest
@testable import Omelette

/// Liquid-glass redesign spec § Screens, "Popover · provider": "hero ring … 'On track'
/// as text". `Popover-Claude.dc.html`: a 116 pt ring, a 16 pt title, 12.5 pt lines, the
/// phrase in the ok text colour.
final class OMHeroLookTests: XCTestCase {
    func testOnTrackIsGreenTextAndTheWarningsAreAmberAndRed() {
        XCTAssertEqual(LimitStatusCopy.phrase(53, finalWarning: 90, resetsAt: .distantFuture, now: Date()), "On track")
        XCTAssertEqual(OMHero.statusToken(53), .okText)
        XCTAssertEqual(OMHero.statusToken(20), .okText)
        XCTAssertEqual(OMHero.statusToken(75), .warning)
        XCTAssertEqual(OMHero.statusToken(95), .critical)
    }

    /// Spec 2026-12-23 UX pass § U2, O5.
    func testVoiceOverHearsThatAUsedUpWindowIsBackAndWhen() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 11, minute: 20))!
        let session = Fixture.bucket(
            id: "five_hour", label: "Current session", percent: 100, resetsAt: now.addingTimeInterval(100 * 60), kind: .session
        )
        let label = OMHero.accessibilityText(
            for: session, mode: .used, finalWarning: 95, muted: false, now: now, calendar: calendar, locale: Locale(identifier: "en_GB")
        )
        XCTAssertTrue(label.hasPrefix("Current session, 100 percent used, limit reached, back at 13:00"), label)
    }

    /// Spec 2026-12-23 UX pass § U2, S8: the provider stopped reporting, so nothing is said about now.
    func testALastKnownWindowHasNoStatusPhraseAndVoiceOverHearsThatItIsLastKnown() {
        for percent in [20.0, 92, 100] {
            let session = Fixture.bucket(id: "five_hour", label: "Current session", percent: percent, kind: .session)
            XCTAssertNil(OMHero.statusText(for: session, finalWarning: 90, muted: true), "\(percent)")
            XCTAssertEqual(
                OMHero.accessibilityText(for: session, mode: .used, finalWarning: 90, muted: true),
                "Current session, \(Int(percent)) percent used, last known"
            )
        }
        let live = Fixture.bucket(id: "five_hour", label: "Current session", percent: 92, kind: .session)
        XCTAssertEqual(OMHero.statusText(for: live, finalWarning: 90, muted: false), "Almost at the limit")
    }

    func testAVerdictThatHitsTheLimitIsAmber() {
        XCTAssertEqual(OMHero.verdictToken(BurnVerdict(willHit: true, text: "At this pace, limit in ~1h 40m")), .warning)
        XCTAssertEqual(OMHero.verdictToken(BurnVerdict(willHit: false, text: "At this pace you won't hit the limit before reset")), .secondary)
    }

    func testTheHeroIsTheMockups116PointRingWithASixteenPointTitle() {
        XCTAssertEqual(OMHero.ringStyle, .slim)
        XCTAssertEqual(OMRing.metrics(size: .hero, style: OMHero.ringStyle).diameter, 116)
        XCTAssertEqual(OMHero.ringSpacing, 18)
        XCTAssertEqual(OMHero.lineSpacing, 3)
        XCTAssertEqual(OMHero.titleSize, 16)
        XCTAssertEqual(OMHero.captionSize, 12.5)
        XCTAssertEqual(OMHero.topInset, 10)
        XCTAssertEqual(OMHero.sideInset, 6)
        XCTAssertEqual(OMHero.bottomInset, 6)
    }
}
