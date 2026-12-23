import XCTest
@testable import Omelette

/// Where a provider's tokens went: spec `docs/superpowers/specs/2026-12-23-features-4.5.md`
/// § F3. A rebuild is a turn of the same chat and the same agent that came after a gap longer
/// than the lifetime of the last cache write, on the same model, with a prompt that did not
/// shrink, and wrote at least 10,000 tokens and half the previous prompt again.
///
/// Turns are priced at Sonnet's list prices (`Fixture.sonnetPrice`): per million tokens, $3
/// fresh input, $0.30 cache read, $3.75 and $6 for the 5-minute and 1-hour cache writes.
final class TokenUseRulesTests: XCTestCase {
    /// 2026-09-06 10:00 UTC, a Sunday.
    private let t0 = Date(timeIntervalSince1970: 1_788_688_800)

    private func minute(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }

    private func turn(
        _ m: Double, chat: String = "chat-a", agent: String? = nil, model: String = "claude-sonnet-4-5",
        input: Int = 0, read: Int = 0, write5m: Int = 0, write1h: Int = 0
    ) -> TurnCost {
        Fixture.promptTurn(
            at: minute(m), chat: chat, input: input, cacheRead: read,
            cacheWrite5m: write5m, cacheWrite1h: write1h, agentID: agent, model: model
        )
    }

    /// The minutes of the turns the rule finds; `compactions` are chat-a's.
    private func rebuilds(_ turns: [TurnCost], compactions: [Double] = []) -> [Double] {
        TokenUseRules.idleRebuilds(turns: turns, compactions: ["chat-a": compactions.map(minute)])
            .map { turns[$0].timestamp.timeIntervalSince(t0) / 60 }
    }

    // MARK: - Rebuilds

    func testAChatsFirstTurnIsNoRebuild() {
        XCTAssertEqual(rebuilds([turn(0, write1h: 60_000)]), [])
        XCTAssertEqual(
            rebuilds([turn(0, write1h: 60_000), turn(90, chat: "chat-b", write1h: 60_000)]), [],
            "another chat's turn is not the one before it"
        )
    }

    func testWritingTheContextAgainAfterMoreThanAnHourIsARebuild() {
        XCTAssertEqual(rebuilds([turn(0, write1h: 60_000), turn(61, write1h: 60_000)]), [61])
        XCTAssertEqual(
            rebuilds([turn(0, write1h: 60_000), turn(60, write1h: 60_000)]), [], "an hour is not longer than an hour"
        )
    }

    func testTheFiveMinuteCacheIsGoneAfterFiveMinutes() {
        XCTAssertEqual(rebuilds([turn(0, write5m: 60_000), turn(6, write5m: 60_000)]), [6])
        XCTAssertEqual(rebuilds([turn(0, write5m: 60_000), turn(5, write5m: 60_000)]), [])
    }

    func testAReadKeepsTheCacheAlive() {
        let writtenAndRead = [turn(0, write1h: 60_000), turn(50, read: 60_000)]
        XCTAssertEqual(rebuilds(writtenAndRead + [turn(100, write1h: 60_000)]), [], "50 minutes after the read")
        XCTAssertEqual(rebuilds(writtenAndRead + [turn(111, write1h: 60_000)]), [111], "61 minutes after it")
    }

    func testInAChatThatMixesLifetimesTheLastWriteSaysHowLongTheCacheLasts() {
        XCTAssertEqual(
            rebuilds([
                turn(0, write5m: 60_000), turn(1, read: 60_000, write1h: 2_000), turn(31, write1h: 62_000),
            ]), [], "the last write lasts an hour"
        )
        XCTAssertEqual(
            rebuilds([
                turn(0, write1h: 60_000), turn(1, read: 60_000, write5m: 2_000), turn(7, write1h: 62_000),
            ]), [7], "the last write lasts five minutes"
        )
    }

    /// The 1-hour part of a prompt comes before the 5-minute part, so the shorter one is the
    /// tail of the chat.
    func testATurnThatWroteBothLifetimesLastsAsLongAsTheShorter() {
        XCTAssertEqual(
            rebuilds([turn(0, write5m: 30_000, write1h: 30_000), turn(6, read: 30_000, write5m: 30_000)]), [6]
        )
    }

    func testAModelSwitchIsNoRebuild() {
        XCTAssertEqual(
            rebuilds([
                turn(0, write1h: 60_000),
                turn(61, model: "claude-opus-4-5", write1h: 60_000),
                turn(130, write1h: 60_000),
            ]), [], "neither to the other model nor back"
        )
    }

    func testAPromptThatShrankIsNoRebuild() {
        XCTAssertEqual(rebuilds([turn(0, write1h: 60_000), turn(61, write1h: 59_999)]), [])
    }

    func testARebuildWritesTenThousandTokensAndHalfThePromptBefore() {
        let small = turn(0, write1h: 12_000)
        XCTAssertEqual(rebuilds([small, turn(61, read: 2_001, write1h: 9_999)]), [], "under 10,000")
        XCTAssertEqual(rebuilds([small, turn(61, read: 2_000, write1h: 10_000)]), [61])
        XCTAssertEqual(
            rebuilds([small, turn(61, read: 2_000, write5m: 4_000, write1h: 6_000)]), [61], "both lifetimes count"
        )
        let large = turn(0, write1h: 100_000)
        XCTAssertEqual(rebuilds([large, turn(61, read: 50_001, write1h: 49_999)]), [], "under half")
        XCTAssertEqual(rebuilds([large, turn(61, read: 50_000, write1h: 50_000)]), [61])
    }

    func testACompactionInTheBreakIsNoRebuild() {
        let chat = [turn(0, write1h: 60_000), turn(61, write1h: 60_000)]
        XCTAssertEqual(rebuilds(chat, compactions: [30]), [])
        XCTAssertEqual(rebuilds(chat, compactions: [-5]), [61], "a compaction before the last turn is not in the break")
        let agent = [turn(0, agent: "agent-1", write1h: 60_000), turn(61, agent: "agent-1", write1h: 60_000)]
        XCTAssertEqual(rebuilds(agent, compactions: [30]), [61], "a chat's compaction is not its sub-agent's")
    }

    func testEachAgentIsJudgedByItsOwnTurns() {
        XCTAssertEqual(
            rebuilds([
                turn(0, write1h: 60_000),
                turn(1, agent: "agent-1", write5m: 40_000),
                turn(2, agent: "agent-2", write5m: 40_000),
                turn(6, agent: "agent-2", read: 40_000),
                turn(8, agent: "agent-1", write5m: 41_000),
                turn(30, write1h: 60_000),
            ]), [8], "agent-1 waited seven minutes, agent-2 four, the chat half an hour"
        )
    }

    func testAChatThatBeganBeforeTheLogIsNoRebuildAtItsFirstTurn() {
        XCTAssertEqual(rebuilds([turn(0, read: 5_000, write1h: 200_000)]), [])
        XCTAssertEqual(
            rebuilds([turn(0, read: 200_000), turn(31, write1h: 200_000)]), [],
            "no write in the log says how long the cache lasts: an hour, the longer guess"
        )
        XCTAssertEqual(rebuilds([turn(0, read: 200_000), turn(61, write1h: 200_000)]), [61])
    }

    func testALogWithoutCacheWritesHasNoRebuild() {
        XCTAssertEqual(rebuilds([turn(0, input: 60_000), turn(600, input: 60_000)]), [], "Codex's logs today")
    }

    func testATurnWithoutAPromptIsPassedOver() {
        XCTAssertEqual(rebuilds([turn(0, write1h: 60_000), turn(50), turn(61, write1h: 60_000)]), [61])
    }

    func testTurnsInAnyOrderAreReadOldestFirst() {
        XCTAssertEqual(rebuilds([turn(61, write1h: 60_000), turn(0, write1h: 60_000)]), [61])
    }

    func testHugeCountersDoNotStopTheRule() {
        XCTAssertEqual(
            rebuilds([
                turn(0, input: .max, read: .max, write1h: .max), turn(61, input: .max, read: .max, write1h: .max),
            ]), [61], "a sum past Int.max stays at Int.max"
        )
    }
}
