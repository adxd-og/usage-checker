import XCTest
@testable import Omelette

/// Independent verification of "Where the tokens went": spec
/// `docs/superpowers/specs/2026-12-23-features-4.5.md` § F3 (a rebuild writes at least half the
/// previous prompt again; the period is thirty calendar days, today included; the rebuild line
/// is there as soon as one turn in the log wrote to the cache, and a zero is shown).
final class TokenUseRulesVerificationTests: XCTestCase {
    /// 2026-09-06 10:00 UTC, a Sunday.
    private let t0 = Date(timeIntervalSince1970: 1_788_688_800)

    private let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }()

    private let us = Locale(identifier: "en_US")

    /// The first minute of the thirty days that end on 6 September: 8 August 00:00 UTC.
    private let periodStart = -29.0 * 24 * 60 - 600

    private func minute(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }

    private func turn(
        _ m: Double, chat: String = "chat-a", agent: String? = nil,
        input: Int = 0, read: Int = 0, write5m: Int = 0, write1h: Int = 0
    ) -> TurnCost {
        Fixture.promptTurn(
            at: minute(m), chat: chat, input: input, cacheRead: read,
            cacheWrite5m: write5m, cacheWrite1h: write1h, agentID: agent
        )
    }

    private func rebuilds(_ turns: [TurnCost]) -> [Double] {
        TokenUseRules.idleRebuilds(turns: turns).map { turns[$0].timestamp.timeIntervalSince(t0) / 60 }
    }

    /// Asked at 20:00 UTC on 6 September.
    private func figures(_ turns: [TurnCost]) -> TokenUse? {
        TokenUseRules.use(of: TurnCostLog(turns: turns), now: minute(600), calendar: utc)
    }

    func testHalfOfAnOddPromptIsNotRoundedDown() {
        // 20,001 tokens: half of them is 10,000 and a half.
        let first = turn(0, write1h: 20_001)
        XCTAssertEqual(rebuilds([first, turn(61, read: 10_001, write1h: 10_000)]), [], "10,000 is under half")
        XCTAssertEqual(rebuilds([first, turn(61, read: 10_000, write1h: 10_001)]), [61])
    }

    func testNothingFromBeforeTheThirtyDaysIsCountedInAnyLine() throws {
        let use = try XCTUnwrap(figures([
            // All of this is older than the period: a rebuild, a sub-agent's dollars, a large read.
            turn(periodStart - 180, write1h: 100_000),
            turn(periodStart - 60, write1h: 100_000),
            turn(periodStart - 50, agent: "agent-1", input: 100_000),
            turn(periodStart - 40, chat: "chat-b", read: 400_000),
            // $3 inside it.
            turn(0, chat: "chat-c", input: 1_000_000),
        ]))

        XCTAssertEqual(use.total, 3, accuracy: 1e-9)
        XCTAssertEqual(use.subAgents, 0, accuracy: 1e-9)
        XCTAssertEqual(use.rebuilds?.count ?? 0, 0)
        XCTAssertEqual(use.rebuilds?.cost ?? 0, 0, accuracy: 1e-9)
        XCTAssertEqual(use.largeContext, 0, accuracy: 1e-9)
    }

    func testAZeroOfRebuildsIsShownWhenTheLogsOnlyWriteIsOlderThanThePeriod() throws {
        let use = try XCTUnwrap(figures([
            turn(periodStart - 60, write1h: 100_000),
            turn(0, chat: "chat-b", input: 1_000_000),
        ]))

        XCTAssertEqual(use.rebuilds, CacheRebuilds(cost: 0, count: 0), "the log did write to the cache")
        XCTAssertEqual(
            TokenUseCopy.rows(use, locale: us).first { $0.title == "Rebuilding the cache after a break" },
            TokenUseRow(title: "Rebuilding the cache after a break", share: "0%", detail: "0 times")
        )
    }
}
