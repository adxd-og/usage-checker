import XCTest
@testable import Omelette

/// Whole-branch ruling R2: what `status.json`'s readers say of a window Claude Code's status line
/// feeds while Claude's own fetch fails. It is current for as long as the app counts it so
/// (`ServiceSnapshot.isLastKnown`), and dated by its own reading. Exact strings, as
/// `MCPSummaryRetainedTests`.
final class FedWindowAdviceTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = locale
        return c
    }
    private let locale = Locale(identifier: "en_GB")
    /// Sunday 2026-09-06 14:05 UTC.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 14, minute: 5))!
    }

    private func session(
        _ percent: Double, readMinutesAgo: Double? = 1, resetsIn minutes: Double? = 100, source: String? = "statusLine"
    ) -> StatusSnapshot.Window {
        StatusSnapshot.Window(
            id: "five_hour", label: "Session", percent: percent,
            resetsAt: minutes.map { now.addingTimeInterval($0 * 60) }, kind: "session",
            source: source, asOf: readMinutesAgo.map { now.addingTimeInterval(-$0 * 60) }
        )
    }

    private func week(_ percent: Double, readMinutesAgo: Double? = nil) -> StatusSnapshot.Window {
        StatusSnapshot.Window(
            id: "seven_day", label: "Weekly", percent: percent,
            resetsAt: now.addingTimeInterval(4 * 86_400 + 10 * 60), kind: "weekly",
            source: readMinutesAgo == nil ? nil : "statusLine",
            asOf: readMinutesAgo.map { now.addingTimeInterval(-$0 * 60) }
        )
    }

    private var opus: StatusSnapshot.Window {
        StatusSnapshot.Window(id: "seven_day_opus", label: "Opus only", percent: 5, kind: "modelSpecific")
    }

    /// Claude's own fetch last answered at 12:50.
    private func claude(_ windows: [StatusSnapshot.Window], retained: Bool = true) -> StatusSnapshot.Service {
        StatusSnapshot.Service(
            id: "claude", name: "Claude", state: retained ? "error" : "ok", retained: retained,
            retainedAt: retained ? now.addingTimeInterval(-75 * 60) : nil, plan: nil, windows: windows
        )
    }

    private var codex: StatusSnapshot.Service {
        StatusSnapshot.Service(
            id: "codex", name: "Codex", state: "ok", retained: false, plan: nil,
            windows: [StatusSnapshot.Window(
                id: "codex_primary", label: "Session", percent: 10,
                resetsAt: now.addingTimeInterval(100 * 60), kind: "session"
            )]
        )
    }

    private func snapshot(_ services: [StatusSnapshot.Service]) -> StatusSnapshot {
        StatusSnapshot(version: StatusSnapshot.currentVersion, updatedAt: now, services: services, agents: .none)
    }

    private func advice(_ services: [StatusSnapshot.Service]) -> String {
        MCPSummary.advice(for: snapshot(services), now: now, calendar: calendar, locale: locale)
    }

    private func sentence(_ service: StatusSnapshot.Service) -> String {
        MCPSummary.serviceSentence(service, now: now, calendar: calendar, locale: locale)
    }

    private func terminal(_ service: StatusSnapshot.Service) -> String {
        StatusText.serviceLine(service, width: 6, now: now, calendar: calendar, locale: locale)
    }

    private func bar(_ service: StatusSnapshot.Service) -> [String] {
        StatusLineText.windowParts(service, mode: .used, now: now, calendar: calendar, locale: locale)
    }

    private let codexAdvice = "Codex's session window is 10% used and resets in 1h 40m (15:45), so there is room to work."

    // MARK: - get_usage's advice

    func testAFedWindowLeadsTheAdviceWhileItsProviderFails() {
        let wait = "Claude's session window is 97% used and resets in 1h 40m (15:45)"
            + " — heavy work should wait for the reset or move to a cheaper model."
        XCTAssertEqual(advice([claude([session(97), week(40)]), codex]), wait)
        XCTAssertEqual(advice([claude([session(97), week(40)])]), wait)
    }

    func testAFedProviderLeavesTheAdviceToAFullerLiveOne() {
        XCTAssertEqual(advice([claude([session(5), week(4)]), codex]), codexAdvice)
    }

    /// A provider with one current window is in the advice with all of them: the week it last read
    /// may be what stops the work, whatever the calm session says. Dated, and no verdict on it.
    func testTheLastKnownWeekOfAFedProviderLeadsWhenItIsTheFullest() {
        let lastSeen = "Claude's weekly window was 80% used when last seen at 12:50, "
            + "so pace against that until it reports again."
        XCTAssertEqual(advice([claude([session(30), week(80)])]), lastSeen)
        XCTAssertEqual(advice([claude([session(30), week(80)]), codex]), lastSeen)
        XCTAssertEqual(advice([codex, claude([session(30), week(80)])]), lastSeen)
    }

    func testACurrentWindowLeadsALastKnownOneAsFull() {
        for windows in [[session(80), week(80)], [week(80), session(80)]] {
            XCTAssertTrue(
                advice([claude(windows)]).hasPrefix("Claude's session window is 80% used"), advice([claude(windows)])
            )
        }
    }

    /// The last-known week has started over since: the fed session is what is left.
    func testALastKnownWeekPastItsResetStaysOutBesideAFedSession() {
        let over = StatusSnapshot.Window(id: "seven_day", label: "Weekly", percent: 80, resetsAt: now, kind: "weekly")
        XCTAssertEqual(
            advice([claude([session(30), over])]),
            "Claude's session window is 30% used and resets in 1h 40m (15:45), so there is room to work."
        )
    }

    /// The bound is the app's: a reading an hour old is last known.
    func testAFedWindowReadAnHourAgoIsLastKnown() {
        let old = claude([session(97, readMinutesAgo: 60), week(40)])
        XCTAssertEqual(advice([old, codex]), codexAdvice)
        XCTAssertEqual(
            advice([old]),
            "Nothing is reporting live: Claude's session window was 97% used when last seen at 13:05, "
                + "so there is no current number to pace against."
        )
    }

    /// The number of a window that has reset is the window before's.
    func testAFedWindowPastItsResetIsNeverUsed() {
        let past = claude([session(97, resetsIn: 0), week(40)])
        XCTAssertEqual(advice([past, codex]), codexAdvice)
        XCTAssertEqual(
            advice([past]),
            "Nothing is reporting live: Claude's weekly window was 40% used when last seen at 12:50, "
                + "so there is no current number to pace against."
        )
    }

    func testAProviderNobodyFeedsStaysOutOfTheAdvice() {
        let failed = claude([session(97, readMinutesAgo: nil, source: nil), week(40)])
        XCTAssertEqual(advice([failed, codex]), codexAdvice)
        XCTAssertEqual(
            advice([failed]),
            "Nothing is reporting live: Claude's session window was 97% used when last seen at 12:50, "
                + "so there is no current number to pace against."
        )
    }

    /// A live provider's window is current whatever its date.
    func testALiveProvidersWindowsAreCurrent() {
        let live = claude([session(97, readMinutesAgo: 90), week(40)], retained: false)
        XCTAssertTrue(advice([live, codex]).hasPrefix("Claude's session window is 97% used"))
        XCTAssertEqual(
            sentence(live),
            "Claude: session 97% from Claude Code at 12:35, resets in 1h 40m (15:45); "
                + "weekly 40%, resets in 4d (Thu 14:15)."
        )
    }

    // MARK: - get_usage's sentence for the provider

    /// "last known" is said of the windows it is true of.
    func testTheProvidersSentenceNamesTheWindowsThatAreLastKnown() {
        XCTAssertEqual(
            sentence(claude([session(97), week(40)])),
            "Claude: session 97% from Claude Code at 14:04, resets in 1h 40m (15:45); "
                + "weekly 40%, resets in 4d (Thu 14:15); "
                + "weekly last known at 12:50; the provider is not reporting now."
        )
        XCTAssertTrue(
            sentence(claude([session(97), week(40), opus]))
                .hasSuffix("; weekly and opus only last known at 12:50; the provider is not reporting now.")
        )
    }

    func testWithEveryWindowFedNoneIsCalledLastKnown() {
        XCTAssertEqual(
            sentence(claude([session(97), week(40, readMinutesAgo: 1)])),
            "Claude: session 97% from Claude Code at 14:04, resets in 1h 40m (15:45); "
                + "weekly 40% from Claude Code at 14:04, resets in 4d (Thu 14:15); the provider is not reporting now."
        )
    }

    func testWithNoCurrentWindowTheSentenceDatesTheProvider() {
        for windows in [
            [session(97, readMinutesAgo: nil, source: nil), week(40)],
            [session(97, readMinutesAgo: 60), week(40)],
            [],
        ] {
            let text = sentence(claude(windows))
            XCTAssertTrue(
                text.hasSuffix("; last known at 12:50; the provider is not reporting now.")
                    || text == "Claude: last known at 12:50; the provider is not reporting now.",
                text
            )
        }
    }

    // MARK: - brioche status

    func testTheTerminalDatesEachWindowByItsOwnReading() {
        XCTAssertEqual(
            terminal(claude([session(97), week(40)])),
            "Claude  Session 97%, resets in 1h 40m (15:45), as of 14:04"
                + " · Weekly 40%, resets in 4d (Thu 14:15), last known 12:50"
        )
        XCTAssertEqual(
            terminal(claude([session(97, readMinutesAgo: 60), week(40)])),
            "Claude  Session 97%, resets in 1h 40m (15:45), last known 13:05"
                + " · Weekly 40%, resets in 4d (Thu 14:15), last known 12:50"
        )
    }

    func testTheTerminalKeepsOneDateWhereNoWindowHasItsOwn() {
        XCTAssertEqual(
            terminal(claude([session(97, readMinutesAgo: nil, source: nil), week(40)])),
            "Claude  Session 97%, resets in 1h 40m (15:45) · Weekly 40%, resets in 4d (Thu 14:15) · (last known 12:50)"
        )
        XCTAssertEqual(
            terminal(claude([session(97), week(40)], retained: false)),
            "Claude  Session 97%, resets in 1h 40m (15:45) · Weekly 40%, resets in 4d (Thu 14:15)"
        )
    }

    // MARK: - brioche statusline

    func testTheStatusLineDatesAFedWindowByItsOwnReading() {
        XCTAssertEqual(bar(claude([session(96), week(40)])), ["◐ 96% (as of 14:04)", "resets in 1h 40m"])
        XCTAssertEqual(
            bar(claude([session(96, readMinutesAgo: 60), week(40)])), ["◐ 96% (as of 13:05)", "resets in 1h 40m"]
        )
        XCTAssertEqual(bar(claude([session(96, resetsIn: -1), week(40)])), ["◐ 96% (as of 14:04)"])
    }

    func testTheStatusLineDatesAnyOtherWindowAsBefore() {
        let unfed = session(96, readMinutesAgo: nil, source: nil)
        XCTAssertEqual(bar(claude([unfed, week(40)])), ["◐ 96% (as of 12:50)", "resets in 1h 40m"])
        XCTAssertEqual(bar(claude([session(96), week(40)], retained: false)), ["◐ 96%", "resets in 1h 40m"])
    }

    // MARK: - One rule in the app and in the file

    /// The app asks its own snapshot, the CLI the file written from it: the same windows are last
    /// known in both, through the file's own coding.
    func testTheAppAndTheFileCallTheSameWindowsLastKnown() throws {
        var seen: Set<Bool> = []
        for state in [ServiceState.ok, .error, .notSignedIn] {
            for age in [-120.0, 0, 60, 3_599, 3_600, 3_601, 7_200] {
                for reset in [-60.0, 0, 1, 6_000, nil] {
                    let service = Fixture.snapshot(id: "claude", buckets: [
                        Fixture.bucket(
                            id: "five_hour", percent: 97,
                            resetsAt: reset.map { now.addingTimeInterval($0) } ?? .distantFuture, kind: .session,
                            source: .statusLine, asOf: now.addingTimeInterval(-age)
                        ),
                        Fixture.bucket(
                            id: "seven_day", percent: 40, resetsAt: now.addingTimeInterval(86_400), kind: .weekly
                        ),
                    ], state: state, at: now.addingTimeInterval(-7_200))
                    let written = StatusFileWriter.build(
                        aliases: .none, services: [service], costs: [:], agents: .none, now: now
                    )
                    let file = try StatusFile.decoder.decode(
                        StatusSnapshot.self, from: StatusFile.encoder.encode(written)
                    )
                    let read = try XCTUnwrap(file.services.first)
                    let inTheFile = read.windows.map { read.isLastKnown($0, now: now) }
                    let inTheApp = service.buckets.map { service.isLastKnown($0, now: now) }
                    XCTAssertEqual(inTheFile, inTheApp, "\(state) read \(age) s ago, resets in \(reset ?? .infinity) s")
                    seen.formUnion(inTheFile)
                }
            }
        }
        XCTAssertEqual(seen, [true, false])
        XCTAssertEqual(FedReadingRules.oldAfter, WidgetMoment.oldAfter, "the widget keeps the bound for itself")
    }
}
