import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5, whole-branch ruling R1: every surface that says when a
/// provider's used-up limit is back names the moment the chat rows name (`LimitBackRules`): the
/// later one, where the session and the week both stand at their limit.
final class LimitBackSurfacesTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = locale
        return c
    }
    private let locale = Locale(identifier: "en_GB")
    /// Sunday 2026-09-06 11:20 UTC.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 11, minute: 20))!
    }
    /// Today 14:05.
    private var today: Date { now.addingTimeInterval(165 * 60) }
    /// Thursday 14:15.
    private var thursday: Date { now.addingTimeInterval(4 * 86_400 + 175 * 60) }

    private func session(_ percent: Double, resetsAt: Date? = nil) -> UsageBucket {
        Fixture.bucket(
            id: "five_hour", label: "Current session", percent: percent, resetsAt: resetsAt ?? today, kind: .session
        )
    }

    private func week(_ percent: Double, resetsAt: Date? = nil) -> UsageBucket {
        Fixture.bucket(
            id: "seven_day", label: "All models", percent: percent, resetsAt: resetsAt ?? thursday, kind: .weekly
        )
    }

    private var fullModelWeek: UsageBucket {
        Fixture.bucket(
            id: "seven_day_opus", label: "Opus only", percent: 100, resetsAt: thursday, kind: .modelSpecific
        )
    }

    private func claude(_ buckets: [UsageBucket]) -> ServiceSnapshot {
        Fixture.snapshot(id: "claude", displayName: "Claude", buckets: buckets, at: now)
    }

    // MARK: - What each surface says

    private func tile(_ service: ServiceSnapshot) throws -> OMTileCaption {
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: service))
        return OMProviderTile.heroCaption(for: service, hero: hero, now: now, calendar: calendar, locale: locale)
    }

    private func tileSpoken(_ service: ServiceSnapshot) throws -> String? {
        let hero = try XCTUnwrap(WindowRanking.tileHero(for: service))
        return OMProviderTile.captionSpoken(for: service, hero: hero, now: now, calendar: calendar, locale: locale)
    }

    private func page(_ service: ServiceSnapshot) throws -> String? {
        let hero = try XCTUnwrap(WindowRanking.detailHero(for: service))
        return OMHero.statusText(
            for: hero, back: service.backAt(hero, now: now), finalWarning: 95,
            muted: service.isLastKnown(hero, now: now), now: now, calendar: calendar, locale: locale
        )
    }

    private func pageSpoken(_ service: ServiceSnapshot) throws -> String {
        let hero = try XCTUnwrap(WindowRanking.detailHero(for: service))
        return OMHero.accessibilityText(
            for: hero, back: service.backAt(hero, now: now), mode: .used, finalWarning: 95,
            muted: service.isLastKnown(hero, now: now), now: now, calendar: calendar, locale: locale
        )
    }

    private func overview(_ service: ServiceSnapshot) -> String? {
        OverviewRingsRules.status(
            for: service, finalWarning: 95, now: now, calendar: calendar, locale: locale
        )?.text
    }

    private func ear(_ service: ServiceSnapshot) throws -> String {
        let alert = try XCTUnwrap(
            PetAlertSelector.alert(in: [service], finalWarning: 95, enabledIDs: nil, now: now)
        )
        return IslandEarCopy.alert(alert, mode: .used, now: now, calendar: calendar, locale: locale)
    }

    /// The moment every surface names must be the rows' own.
    private func rows(_ service: ServiceSnapshot) -> Date? {
        AppState.claudeLimitReset(
            in: UsageSnapshot(services: [service], fetchedAt: now, isStale: false, lastError: nil), now: now
        )
    }

    // MARK: - Tests

    func testWithTheSessionAndTheWeekUsedUpEverySurfaceNamesTheWeeksReset() throws {
        let both = claude([session(100), week(100)])

        XCTAssertEqual(rows(both), thursday)
        XCTAssertEqual(try tile(both), OMTileCaption(title: "Limit reached", value: "back at Thu 14:15"))
        XCTAssertEqual(try tileSpoken(both), "limit reached, back at Thu 14:15")
        XCTAssertEqual(try page(both), "Limit reached · back at Thu 14:15")
        XCTAssertEqual(overview(both), "Limit reached · back at Thu 14:15")
        XCTAssertEqual(try ear(both), "Claude session 100 percent used, limit reached, back at Thu 14:15, open Claude")
    }

    /// The page draws the session's own reset beside the ring, so VoiceOver reads it too.
    func testThePageStillReadsItsWindowsOwnResetWhenAnotherKeepsItWaiting() throws {
        XCTAssertEqual(
            try pageSpoken(claude([session(100), week(100)])),
            "Current session, 100 percent used, limit reached, back at Thu 14:15, resets in 2h 45m (14:05)"
        )
        XCTAssertEqual(
            try pageSpoken(claude([session(100), week(40)])),
            "Current session, 100 percent used, limit reached, back at 14:05"
        )
    }

    /// The other way round: the week ends first, and the session it ends in is still used up.
    func testAWeekThatEndsBeforeTheSessionWaitsForTheSession() throws {
        let both = claude([session(100), week(100, resetsAt: now.addingTimeInterval(60 * 60))])

        XCTAssertEqual(try tile(both).value, "back at 14:05")
        XCTAssertEqual(overview(both), "Limit reached · back at 14:05")
        XCTAssertEqual(try ear(both), "Claude session 100 percent used, limit reached, back at 14:05, open Claude")
    }

    func testASessionUsedUpAloneNamesItsOwnReset() throws {
        for other in [week(40), week(99.6)] {
            let alone = claude([session(100), other])

            XCTAssertEqual(try tile(alone), OMTileCaption(title: "Limit reached", value: "back at 14:05"))
            XCTAssertEqual(try tileSpoken(alone), "limit reached, back at 14:05")
            XCTAssertEqual(try page(alone), "Limit reached · back at 14:05")
            XCTAssertEqual(overview(alone), "Limit reached · back at 14:05")
            XCTAssertEqual(try ear(alone), "Claude session 100 percent used, limit reached, back at 14:05, open Claude")
        }
    }

    /// Which window a surface shows is another question: the tile and the page still show the
    /// calm session, and what they say of it is about it alone.
    func testAWeekUsedUpUnderACalmSessionChangesNothingTheSessionSays() throws {
        let calm = claude([session(40), week(100)])

        XCTAssertEqual(try tile(calm), OMTileCaption(title: "Session", value: "2h 45m left"))
        XCTAssertEqual(try tileSpoken(calm), "resets in 2h 45m (14:05)")
        XCTAssertEqual(try page(calm), "Plenty of headroom")
        XCTAssertEqual(overview(calm), "Limit reached · back at Thu 14:15")
        XCTAssertEqual(try ear(calm), "Claude week 100 percent used, limit reached, back at Thu 14:15, open Claude")
    }

    /// One model's week stops that model alone (`LimitBackRules`' order): the session decides.
    func testAModelsOwnWeekDoesNotHoldBackTheSession() throws {
        let service = claude([session(100), fullModelWeek])

        XCTAssertEqual(rows(service), today)
        XCTAssertEqual(try tile(service).value, "back at 14:05")
        XCTAssertEqual(try page(service), "Limit reached · back at 14:05")
        XCTAssertEqual(overview(service), "Limit reached · back at 14:05")
        XCTAssertEqual(try ear(service), "Claude session 100 percent used, limit reached, back at 14:05, open Claude")
        XCTAssertEqual(service.backAt(fullModelWeek, now: now), thursday, "that model waits for its own week")
    }

    /// The week was read hours ago at its limit and has not reset since: it still holds, as the
    /// chat rows say. The session Claude Code feeds is what the surfaces show.
    func testALastKnownWeekStillAtItsLimitHoldsBackACurrentSession() throws {
        let fed = Fixture.claudeFedByTheStatusLine(
            minutesAgo: 1, now: now, session: 100, week: 100, sessionResetsIn: 165
        )

        XCTAssertEqual(rows(fed), now.addingTimeInterval(2 * 86_400))
        XCTAssertEqual(try tile(fed), OMTileCaption(title: "Limit reached", value: "back at Tue 11:20"))
        XCTAssertEqual(try tileSpoken(fed), "limit reached, back at Tue 11:20")
        XCTAssertEqual(try page(fed), "Limit reached · back at Tue 11:20")
        XCTAssertEqual(overview(fed), "Limit reached · back at Tue 11:20")
        XCTAssertEqual(try ear(fed), "Claude session 100 percent used, limit reached, back at Tue 11:20, open Claude")
    }

    func testALastKnownWeekPastItsResetCountsForNothing() throws {
        let fedSession = Fixture.bucket(
            id: "five_hour", label: "Current session", percent: 100, resetsAt: today, kind: .session,
            source: .statusLine, asOf: now.addingTimeInterval(-60)
        )
        let fed = Fixture.snapshot(
            id: "claude", displayName: "Claude",
            buckets: [fedSession, week(100, resetsAt: now.addingTimeInterval(-60))],
            state: .error, at: now.addingTimeInterval(-3 * 3600)
        )

        XCTAssertEqual(rows(fed), today)
        XCTAssertEqual(try tile(fed), OMTileCaption(title: "Limit reached", value: "back at 14:05"))
        XCTAssertEqual(try page(fed), "Limit reached · back at 14:05")
        XCTAssertEqual(overview(fed), "Limit reached · back at 14:05")
        XCTAssertEqual(try ear(fed), "Claude session 100 percent used, limit reached, back at 14:05, open Claude")
    }

    func testALastKnownUsedUpWindowStillOnlySaysWhenItWasRead() throws {
        let closed = Fixture.snapshot(
            id: "claude", displayName: "Claude", buckets: [session(100), week(100)], state: .error,
            at: now.addingTimeInterval(-3600)
        )

        XCTAssertEqual(try tile(closed), OMTileCaption(title: "Last known", value: "10:20"))
        XCTAssertNil(try page(closed))
        XCTAssertNil(overview(closed))
        XCTAssertNil(PetAlertSelector.alert(in: [closed], finalWarning: 95, enabledIDs: nil, now: now))
    }

    /// The session's reset has passed and the next poll has not come: the week still holds.
    func testASessionJustPastItsResetNamesTheWeeksReturn() throws {
        let past = claude([session(100, resetsAt: now.addingTimeInterval(-5)), week(100)])

        XCTAssertEqual(try tile(past), OMTileCaption(title: "Limit reached", value: "back at Thu 14:15"))
        XCTAssertEqual(try tileSpoken(past), "limit reached, back at Thu 14:15")
    }

    /// Neither a spent pool nor a window without a reset time names a moment of its own.
    func testAPoolAndAWindowWithoutAResetNameNoLaterMoment() {
        let promo = Fixture.bucket(
            id: "seven_day_promotional", label: "Promotional", percent: 100, resetsAt: thursday, kind: .weekly
        )
        XCTAssertEqual(claude([session(100), promo]).backAt(session(100), now: now), today)
        XCTAssertEqual(claude([session(100), promo]).backAt(promo, now: now), thursday)

        let endless = week(100, resetsAt: .distantFuture)
        XCTAssertEqual(claude([session(100), endless]).backAt(session(100), now: now), today)
        XCTAssertEqual(claude([session(100), endless]).backAt(endless, now: now), .distantFuture)
    }

    /// Claude's reset moves by a fraction of a second between polls and the rule answers to the
    /// minute: a window that waits for nothing else keeps its own date to the second.
    func testAWindowUsedUpAloneKeepsItsOwnDateToTheSecond() {
        let odd = today.addingTimeInterval(-20)
        XCTAssertEqual(claude([session(100, resetsAt: odd), week(40)]).backAt(session(100, resetsAt: odd), now: now), odd)
    }
}
