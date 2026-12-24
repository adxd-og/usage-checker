import XCTest
@testable import Omelette

/// Liquid-glass spec § Screens, the History rows: the page is "History", and one line
/// under the title says where its numbers come from. On a subscription that line is
/// also where the dollars are called API-equivalent, once for the page (CLAUDE.md,
/// Conventions).
final class HistoryCopySubtitleTests: XCTestCase {
    func testThePageIsCalledHistory() {
        XCTAssertEqual(HistoryCopy.title, "History")
    }

    func testASubscriptionsDollarsAreCalledApiEquivalentOnce() {
        XCTAssertEqual(
            HistoryCopy.subtitle(
                showsQuota: false, providerName: "Claude",
                sourceName: "Claude Code's session logs", isPayAsYouGo: false
            ),
            "API-equivalent cost from Claude Code's session logs, not your subscription bill"
        )
    }

    func testPayAsYouGoDollarsAreTheBill() {
        XCTAssertEqual(
            HistoryCopy.subtitle(
                showsQuota: false, providerName: "Claude",
                sourceName: "Claude Code's session logs", isPayAsYouGo: true
            ),
            "Cost from Claude Code's session logs"
        )
    }

    func testALogWithNoNameStillReadsAsASentence() {
        XCTAssertEqual(
            HistoryCopy.subtitle(showsQuota: false, providerName: "Grok", sourceName: nil, isPayAsYouGo: false),
            "API-equivalent cost from local CLI logs, not your subscription bill"
        )
    }

    func testAQuotaOnlyProviderIsAboutHowFullItsWindowsRan() {
        for isPayAsYouGo in [false, true] {
            XCTAssertEqual(
                HistoryCopy.subtitle(
                    showsQuota: true, providerName: "Antigravity",
                    sourceName: nil, isPayAsYouGo: isPayAsYouGo
                ),
                "How full Antigravity usage windows ran"
            )
        }
    }

    func testTheCodexLogIsNamedTheWayCostSourceNamesIt() {
        XCTAssertEqual(
            HistoryCopy.subtitle(
                showsQuota: false, providerName: "Codex",
                sourceName: DashboardState.costSource(for: "codex").longName, isPayAsYouGo: false
            ),
            "API-equivalent cost from the Codex CLI's session logs, not your subscription bill"
        )
    }
}

/// The Cost/Tokens switch names itself for VoiceOver; the control's default is "Provider".
final class HistoryCopyControlsTests: XCTestCase {
    func testTheUnitSwitchIsCalledUnit() {
        XCTAssertEqual(HistoryCopy.modePickerLabel, "Unit")
    }
}

/// The Sessions card's words (`Dashboard-History-Cost`, `-Chats`). The 2.x "top spend"
/// and "exec" chips become words on the project line (spec § Principles 2).
final class HistoryCopySessionsTests: XCTestCase {
    /// Spec 2026-12-23 UX pass § U5, S37: a conversation is a chat; the five-hour window is the
    /// session.
    func testTheCardIsCalledChats() {
        XCTAssertEqual(HistoryCopy.sessionsTitle, "Chats")
    }

    func testACutListSaysHowManyOfHowMany() {
        XCTAssertEqual(HistoryCopy.sessionCount(shown: 4, total: 103), "4 of 103")
        XCTAssertEqual(HistoryCopy.sessionCount(shown: 15, total: 1_204), "15 of 1,204")
    }

    func testAWholeListIsJustItsCount() {
        XCTAssertEqual(HistoryCopy.sessionCount(shown: 7, total: 7), "7")
    }

    func testTheColumnsAreTheMockupsFive() {
        XCTAssertEqual(HistoryCopy.sessionColumns, ["Chat", "Last active", "Turns", "Tokens", "Cost"])
    }

    func testCountsAreGroupedTheWayTheDollarsAre() {
        XCTAssertEqual(HistoryCopy.count(1_729), "1,729")
        XCTAssertEqual(HistoryCopy.count(2), "2")
    }

    func testTheProjectLineCarriesWhatTheChipsUsedToSay() {
        XCTAssertEqual(HistoryCopy.sessionSubtitle(project: "Usage tracker", isTop: false, origin: nil), "Usage tracker")
        XCTAssertEqual(HistoryCopy.sessionSubtitle(project: "Usage tracker", isTop: true, origin: nil), "Usage tracker · top spend")
        XCTAssertEqual(HistoryCopy.sessionSubtitle(project: "alpha", isTop: true, origin: "codex_exec"), "alpha · top spend · exec")
        XCTAssertEqual(HistoryCopy.sessionSubtitle(project: "alpha", isTop: false, origin: "codex-tui"), "alpha")
    }

    func testANarrowRowFoldsItsFiguresIntoOneCaption() {
        XCTAssertEqual(
            HistoryCopy.narrowCaption(lastActive: "Today 14:05", turns: 1_729, tokens: 350_900_000),
            "Today 14:05 · 1,729 turns · 350.9M tokens"
        )
        XCTAssertEqual(
            HistoryCopy.narrowCaption(lastActive: "Tue 09:12", turns: 1, tokens: 800),
            "Tue 09:12 · 1 turn · 800 tokens"
        )
    }

    /// Spec 2026-12-23 UX pass § U6, S18: "a Sessions row is one element with a spoken line".
    func testAChatIsReadInOneLineWithItsUnits() {
        XCTAssertEqual(
            HistoryCopy.chatSpoken(
                title: "Fix the release script", subtitle: "Usage tracker · top spend", lastActive: "Today 14:05",
                turns: 1_742, tokens: 10_200_000, cost: "$38.10"
            ),
            "Fix the release script, Usage tracker, top spend, Today 14:05, 1,742 turns, 10.2M tokens, $38.10"
        )
        XCTAssertEqual(
            HistoryCopy.chatSpoken(
                title: "Checkout", subtitle: "alpha", lastActive: "Tue 09:12", turns: 1, tokens: 800, cost: "—"
            ),
            "Checkout, alpha, Tue 09:12, 1 turn, 800 tokens", "a chat without a price speaks no dash"
        )
    }

    func testTheSortSwitchIsCalledSort() {
        XCTAssertEqual(HistoryCopy.sortPickerLabel, "Sort")
    }
}

/// An open chat's words (`Dashboard-History-Chats`).
final class HistoryCopyOpenChatTests: XCTestCase {
    func testThePanelsWordsAreTheMockups() {
        XCTAssertEqual(HistoryCopy.moneyTitle(hasCost: true), "Where the money went")
        XCTAssertEqual(HistoryCopy.moneyTitle(hasCost: false), "Tokens by type")
        XCTAssertEqual(HistoryCopy.thinkingLabel, "Thinking")
        XCTAssertEqual(HistoryCopy.thinkingNote, "in output")
        XCTAssertEqual(HistoryCopy.subAgentsTitle, "Sub-agents")
        XCTAssertEqual(HistoryCopy.agentColumns, ["Agent", "Model", "Effort", "Turns", "Tokens", "Cost"])
        XCTAssertEqual(HistoryCopy.dayColumns, ["Day", "Turns", "Tokens", "Cost"])
    }

    func testANarrowAgentRowFoldsItsColumnsIntoACaption() {
        let agent = HistoryAgentRow(
            id: "x", name: "planner", model: "Opus 5.5", effort: "xhigh",
            turns: "87", tokens: "31.9M", cost: "$15.37", isMain: false
        )
        XCTAssertEqual(HistoryCopy.agentCaption(agent), "Opus 5.5 · xhigh · 87 turns · 31.9M")
        let main = HistoryAgentRow(
            id: "main", name: "Main thread", model: "", effort: "",
            turns: "282", tokens: "80.9M", cost: "$65.89", isMain: true
        )
        XCTAssertEqual(HistoryCopy.agentCaption(main), "282 turns · 80.9M")
    }

    func testACutModelNameIsWholeInItsTooltip() {
        func columns(effort: String?) -> SessionModelColumns {
            SessionModelColumns(
                id: "m", model: "Gemini 3.8 Flash Preview", effort: effort, turns: "3", tokens: "4k", cost: "$0.10"
            )
        }
        XCTAssertEqual(HistoryCopy.modelName(columns(effort: "xhigh")), "Gemini 3.8 Flash Preview xhigh")
        XCTAssertEqual(HistoryCopy.modelName(columns(effort: nil)), "Gemini 3.8 Flash Preview")
    }

    func testATablesRowIsReadInOneLineWithoutItsDashes() {
        XCTAssertEqual(
            HistoryCopy.tableRowSpoken(["planner", "Opus 5.5", "xhigh"], turns: "87", tokens: "31.9M", cost: "$15.37"),
            "planner, Opus 5.5, xhigh, 87 turns, 31.9M tokens, $15.37"
        )
        XCTAssertEqual(
            HistoryCopy.tableRowSpoken(["explore", "Haiku 4.5", "—"], turns: "1", tokens: "4k", cost: "—"),
            "explore, Haiku 4.5, 1 turn, 4k tokens"
        )
        XCTAssertEqual(
            HistoryCopy.tableRowSpoken(["Main thread", "", ""], turns: "282", tokens: "80.9M", cost: "$65.89"),
            "Main thread, 282 turns, 80.9M tokens, $65.89"
        )
    }

    func testASubAgentOfOneTurnSaysOneTurn() {
        let agent = HistoryAgentRow(
            id: "x", name: "planner", model: "Opus 5.5", effort: "xhigh",
            turns: "1", tokens: "31.9K", cost: "$0.37", isMain: false
        )
        XCTAssertEqual(HistoryCopy.agentCaption(agent), "Opus 5.5 · xhigh · 1 turn · 31.9K")
    }
}

/// The chart card's words and figures (`Dashboard-History-Cost`, `-Tokens`).
final class HistoryCopyChartTests: XCTestCase {
    func testTheCardIsNamedForItsUnit() {
        XCTAssertEqual(HistoryCopy.chartTitle(mode: .cost), "Cost per day")
        XCTAssertEqual(HistoryCopy.chartTitle(mode: .tokens), "Tokens per day")
    }

    func testTheCostCardsHeaderIsTheDayCountAndTheRangesTotal() {
        XCTAssertEqual(HistoryCopy.chartSummary(HistoryRangeSummary(dayCount: 7, cost: 3_245.6, activeDays: 7)), "7 days · $3,245.60")
        XCTAssertEqual(HistoryCopy.chartSummary(HistoryRangeSummary(dayCount: 1, cost: 0, activeDays: 0)), "1 day · $0.00")
        XCTAssertEqual(HistoryCopy.chartSummary(HistoryRangeSummary(dayCount: 365, cost: 12_884.93, activeDays: 49)), "365 days · $12,885")
    }

    func testDollarsAreGroupedWithTwoDecimals() {
        XCTAssertEqual(HistoryCopy.dollars(1_352.28), "$1,352.28")
        XCTAssertEqual(HistoryCopy.dollars(0.07), "$0.07")
    }

    func testTheCostAxisPrintsWholeDollarsWhereItCan() {
        XCTAssertEqual(HistoryCopy.costAxisLabel(0), "$0")
        XCTAssertEqual(HistoryCopy.costAxisLabel(1_500), "$1,500")
        XCTAssertEqual(HistoryCopy.costAxisLabel(0.5), "$0.50")
    }

    func testTheTokenAxisPrintsBillionsAndMillionsWithoutAFractionWhereItCan() {
        XCTAssertEqual(HistoryCopy.tokenAxisLabel(0), "0")
        XCTAssertEqual(HistoryCopy.tokenAxisLabel(500_000_000), "500M")
        XCTAssertEqual(HistoryCopy.tokenAxisLabel(1_000_000_000), "1B")
        XCTAssertEqual(HistoryCopy.tokenAxisLabel(2_500_000_000), "2.5B")
        XCTAssertEqual(HistoryCopy.tokenAxisLabel(1_500_000), "1.5M")
        XCTAssertEqual(HistoryCopy.tokenAxisLabel(250_000), "250k")
        XCTAssertEqual(HistoryCopy.tokenAxisLabel(800), "800")
    }

    func testABarsFigureIsWholeDollarsFromTen() {
        XCTAssertEqual(HistoryCopy.costBarLabel(518.2), "$518")
        XCTAssertEqual(HistoryCopy.costBarLabel(1_352.28), "$1,352")
        XCTAssertEqual(HistoryCopy.costBarLabel(9.99), "$9.99")
        XCTAssertEqual(HistoryCopy.costBarLabel(4.734), "$4.73")
    }

    func testATokenBarsFigureIsTheTokenFormat() {
        XCTAssertEqual(HistoryCopy.tokenBarLabel(505_500_000), "505.5M")
        XCTAssertEqual(HistoryCopy.tokenBarLabel(4_800_000), "4.8M")
    }

    func testTheAxisNamesADayTheWayTheChatListDoes() {
        // 2026-08-30 00:00 UTC.
        let day = Date(timeIntervalSince1970: 1_788_048_000)
        XCTAssertEqual(HistoryCopy.axisDay(day, calendar: SessionFixture.calendar, locale: SessionFixture.locale), "30 Aug")
    }

    func testAnEmptyChartSaysSoAndAsksForARun() {
        XCTAssertEqual(HistoryCopy.emptyChartTitle, "No CLI usage in this range")
        XCTAssertEqual(HistoryCopy.emptyChartHint(command: "codex"), "Run `codex` to start collecting data")
    }
}

/// The quota chart's figures and its empty state.
final class HistoryCopyQuotaTests: XCTestCase {
    /// Sunday 6 September 2026, 12:00 UTC.
    private let noon = Date(timeIntervalSince1970: 1_788_696_000)

    func testPercentagesAreWhole() {
        XCTAssertEqual(HistoryCopy.percent(28.6), "29%")
        XCTAssertEqual(HistoryCopy.percent(0), "0%")
        XCTAssertEqual(HistoryCopy.percent(100), "100%")
    }

    func testTheTimeAxisNamesHoursDaysOrMonths() {
        XCTAssertEqual(
            HistoryCopy.quotaAxisLabel(noon, range: .oneDay, calendar: SessionFixture.calendar, locale: SessionFixture.locale),
            "12:00"
        )
        XCTAssertEqual(
            HistoryCopy.quotaAxisLabel(noon, range: .sevenDays, calendar: SessionFixture.calendar, locale: SessionFixture.locale),
            "6 Sep"
        )
        XCTAssertEqual(
            HistoryCopy.quotaAxisLabel(noon, range: .oneYear, calendar: SessionFixture.calendar, locale: Locale(identifier: "en_US")),
            "Sep"
        )
    }

    func testAnEmptyQuotaChartSaysWhoseAndWhen() {
        XCTAssertEqual(HistoryCopy.noQuotaTitle(provider: "Antigravity"), "No quota recorded yet for Antigravity")
        XCTAssertEqual(
            HistoryCopy.noQuotaHint,
            "Windows are recorded on every successful poll — this fills in as the app runs."
        )
    }
}

/// The quota-only screen's one line (spec § Removals: the sidebar's "usage history
/// only" fact lands here), from `Dashboard-Quota-History`.
final class HistoryCopyQuotaNoteTests: XCTestCase {
    func testAntigravitySaysItKeepsNoTokenLog() {
        XCTAssertEqual(
            HistoryCopy.quotaOnlyNote(provider: "antigravity"),
            "Antigravity keeps no local token log, so there are no costs or chats here. Quota over time is charted instead."
        )
    }

    /// Liquid-glass spec § Packages P8: the Gemini CLI's own sentence went with the
    /// provider. A `gemini` id is named from the id, like any other.
    func testTheRemovedGeminiIDIsNamedFromItsIDLikeAnyOther() {
        XCTAssertEqual(
            HistoryCopy.quotaOnlyNote(provider: "gemini"),
            "Gemini keeps no local token log, so there are no costs or chats here. Quota over time is charted instead."
        )
    }

    func testAnyOtherProviderIsNamedFromItsID() {
        XCTAssertEqual(
            HistoryCopy.quotaOnlyNote(provider: "new_thing"),
            "New Thing keeps no local token log, so there are no costs or chats here. Quota over time is charted instead."
        )
    }
}

/// The calendar card's header (`Dashboard-History-Calendar`).
final class HistoryCopyCalendarTests: XCTestCase {
    func testTheTitleNamesTheUnitAndTheRange() {
        XCTAssertEqual(HistoryCopy.calendarTitle(range: .oneYear, showsQuota: false), "Cost per day, last year")
        XCTAssertEqual(HistoryCopy.calendarTitle(range: .ninetyDays, showsQuota: false), "Cost per day, last 90 days")
        XCTAssertEqual(HistoryCopy.calendarTitle(range: .sevenDays, showsQuota: false), "Cost per day, last 7 days")
        XCTAssertEqual(HistoryCopy.calendarTitle(range: .oneDay, showsQuota: false), "Cost per day, last 24 hours")
        XCTAssertEqual(HistoryCopy.calendarTitle(range: .thirtyDays, showsQuota: true), "Daily peak, last 30 days")
    }

    /// Spec 2026-12-23 UX pass § U6, S11: the header has said the total and the active days, or how
    /// many days stood at the limit.
    func testTheCalendarSaysItsHighestDayAndAQuotaOneNothingMore() {
        let days = [12, 1_352.28].enumerated().map {
            HistoryDay(
                day: SessionFixture.at(daysBefore: Double(4 - $0.offset)), cost: $0.element, tokens: 0, turns: 1, breakdown: .zero
            )
        }
        func spoken(showsQuota: Bool) -> String {
            HistoryCopy.calendarSpoken(
                days, showsQuota: showsQuota, calendar: SessionFixture.calendar, locale: SessionFixture.locale
            )
        }
        XCTAssertEqual(spoken(showsQuota: false), "Highest on Thu, 3 Sep, $1,352.28")
        XCTAssertEqual(spoken(showsQuota: true), "")
    }

    func testActiveDaysCountsDaysWithDollars() {
        XCTAssertEqual(HistoryCopy.activeDays(49), "49 active days")
        XCTAssertEqual(HistoryCopy.activeDays(1), "1 active day")
        XCTAssertEqual(HistoryCopy.activeDays(0), "0 active days")
    }

    /// Spec 2026-12-23 UX pass § U5, S32: a quota square's tooltip, its peak rounded as the ring's.
    func testAQuotaSquareNamesItsDayItsPeakAndTheWindowThatPeaked() {
        XCTAssertEqual(
            HistoryCopy.quotaTooltip(date: "Sep 6, 2026", peak: 72.5, window: "All models"),
            "Sep 6, 2026: peak 73% (All models)"
        )
    }

    func testAQuotaCalendarSaysHowManyRecordedDaysHitTheLimit() {
        XCTAssertEqual(HistoryCopy.daysAtLimit(3, of: 28), "3 of 28 days at limit")
        XCTAssertEqual(HistoryCopy.daysAtLimit(0, of: 1), "0 of 1 day at limit")
        XCTAssertNil(HistoryCopy.daysAtLimit(0, of: 0), "nothing recorded, nothing to say")
    }

    func testTheCalendarSaysItIsLoading() {
        XCTAssertEqual(HistoryCopy.calendarLoading, "Loading…")
    }
}

/// The Chart/Calendar switch names itself for VoiceOver.
final class HistoryCopyViewPickerTests: XCTestCase {
    func testTheViewSwitchIsCalledView() {
        XCTAssertEqual(HistoryCopy.viewPickerLabel, "View")
    }
}
