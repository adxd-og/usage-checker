import XCTest
@testable import Omelette

/// Fixture logs mimic what the Grok CLI writes to
/// `~/.grok/sessions/<percent-encoded-cwd>/<session-uuid>/updates.jsonl`.
///
/// Dollars are asserted against `costUsdTicks`, the CLI's own figure, so nothing here
/// depends on a price table or on the network: `ModelsDevPricing` never runs in this
/// target, which is also why the un-ticked turn below must come out at $0.
final class GrokUsageAggregatorTests: XCTestCase {
    private var root: URL!
    /// Taken when a test first asks, not when XCTest builds every test case at the start of the
    /// run, and at least an hour into the local day: a "today" turn is stamped a second before
    /// it, in whole seconds, and a test that ran in the first second after local midnight would
    /// file it under yesterday.
    private lazy var now: Date = {
        let real = Date()
        return max(real, Calendar.current.startOfDay(for: real).addingTimeInterval(3600))
    }()

    /// Deliberately outside the tester's home directory: `ProjectName` strips a home
    /// prefix, and a fixture whose display name moved with whoever ran the suite
    /// would be untestable.
    private let alphaDir = "%2Ftmp%2FGrok%20Fixtures%2Falpha%20app"
    private let betaDir = "%2Ftmp%2FGrok%20Fixtures%2Fbeta"
    private let alphaName = "Grok Fixtures / alpha app"
    private let betaName = "Grok Fixtures / beta"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("GrokUsageAggregatorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        // `ModelPricing.dynamicTable` is process-global; a test that seeds it must not
        // leave rates behind for the next one.
        ModelPricing.updateDynamic([:])
    }

    // MARK: - Fixture writing

    private struct ModelFixture {
        let model: String
        let input: Int
        let output: Int
        let cachedRead: Int
        let cacheCreation: Int
        let reasoning: Int
        let ticks: Int?

        init(
            _ model: String, input: Int, output: Int, cachedRead: Int = 0,
            cacheCreation: Int = 0, reasoning: Int = 0, ticks: Int?
        ) {
            self.model = model
            self.input = input
            self.output = output
            self.cachedRead = cachedRead
            self.cacheCreation = cacheCreation
            self.reasoning = reasoning
            self.ticks = ticks
        }

        var counters: String {
            var s = "\"inputTokens\":\(input),\"outputTokens\":\(output),\"totalTokens\":\(input + output),"
            s += "\"cachedReadTokens\":\(cachedRead),\"cacheCreationTokens\":\(cacheCreation),"
            s += "\"reasoningTokens\":\(reasoning),"
            s += "\"modelCalls\":1,\"apiDurationMs\":100"
            if let ticks { s += ",\"costUsdTicks\":\(ticks)" }
            return s
        }

        var json: String { "\"\(model)\":{\(counters)}" }
    }

    /// `total` overrides the turn's own `usage.totalTokens`, which the CLI reports for
    /// the whole turn and need not equal the sum of the `modelUsage` rows.
    private func turnLine(
        eventID: String,
        secondsAgo: Double,
        ticks: Int?,
        models: [ModelFixture],
        total: Int? = nil,
        session: String = "01a04037-5a18-7133-b080-1d52b67ec4a3"
    ) -> String {
        let ts = Int(now.addingTimeInterval(-secondsAgo).timeIntervalSince1970)
        let input = models.reduce(0) { $0 + $1.input }
        let output = models.reduce(0) { $0 + $1.output }
        let cached = models.reduce(0) { $0 + $1.cachedRead }
        let created = models.reduce(0) { $0 + $1.cacheCreation }
        let reasoning = models.reduce(0) { $0 + $1.reasoning }
        var usage = "\"inputTokens\":\(input),\"outputTokens\":\(output),"
        usage += "\"totalTokens\":\(total ?? (input + output)),"
        usage += "\"cachedReadTokens\":\(cached),\"cacheCreationTokens\":\(created),"
        usage += "\"reasoningTokens\":\(reasoning),"
        usage += "\"modelCalls\":\(models.count),\"apiDurationMs\":100"
        if let ticks { usage += ",\"costUsdTicks\":\(ticks)" }
        usage += ",\"modelUsage\":{\(models.map(\.json).joined(separator: ","))},\"numTurns\":1"
        return """
        {"timestamp":\(ts),"method":"_x.ai/session/update","params":{"sessionId":"\(session)",\
        "update":{"sessionUpdate":"turn_completed","prompt_id":"p","stop_reason":"end_turn",\
        "usage":{\(usage)}},"_meta":{"eventId":"\(eventID)","agentTimestampMs":\(ts * 1000)}}}
        """
    }

    /// A streamed chunk — the overwhelming majority of the log. The word
    /// "turn_completed" sits in its text on purpose: skipping these has to be decided
    /// by `sessionUpdate`, not by whether the marker appears somewhere in the line.
    private func noiseLine(secondsAgo: Double) -> String {
        let ts = Int(now.addingTimeInterval(-secondsAgo).timeIntervalSince1970)
        return """
        {"timestamp":\(ts),"method":"session/update","params":{"sessionId":"s",\
        "update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text",\
        "text":"about to log turn_completed with usage"}},"_meta":{"eventId":"noise-\(Int(secondsAgo))"}}}
        """
    }

    /// A recap event that both names `turn_completed` and restates its usage. It is the
    /// one shape that gets past the byte prefilter without being a billable turn, and
    /// counting it would bill the same tokens twice — `sessionUpdate` decides, not the
    /// presence of the word or of a `usage` block.
    private func recapLine(secondsAgo: Double) -> String {
        let ts = Int(now.addingTimeInterval(-secondsAgo).timeIntervalSince1970)
        return """
        {"timestamp":\(ts),"method":"_x.ai/session/update","params":{"sessionId":"s",\
        "update":{"sessionUpdate":"session_recap","lastEvent":"turn_completed",\
        "usage":{"inputTokens":500,"outputTokens":5,"totalTokens":505,\
        "cachedReadTokens":0,"cacheCreationTokens":0,"costUsdTicks":500000000,\
        "modelUsage":{"grok-4.6-build":{"inputTokens":500,"outputTokens":5,\
        "totalTokens":505,"costUsdTicks":500000000}},"numTurns":1}},\
        "_meta":{"eventId":"recap-\(Int(secondsAgo))","agentTimestampMs":\(ts * 1000)}}}
        """
    }

    private func write(_ lines: [String], project: String, session: String = "session-uuid") throws {
        let dir = root
            .appendingPathComponent(project, isDirectory: true)
            .appendingPathComponent(session, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n")
            .write(to: dir.appendingPathComponent("updates.jsonl"), atomically: true, encoding: .utf8)
    }

    private func loaded() async -> GrokUsageAggregator {
        let aggregator = GrokUsageAggregator(rootURL: root)
        await aggregator.refresh()
        return aggregator
    }

    private func lastHour(_ aggregator: GrokUsageAggregator) async -> WindowUsage {
        await aggregator.usage(from: now.addingTimeInterval(-3600), to: now)
    }

    // MARK: - Cost

    func testCostTicksBecomeDollars() async throws {
        // The worked example from the CLI: 8790 in + 37 out on grok-4.6 = $0.017802.
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 178_020_000,
            models: [ModelFixture("grok-4.6-build", input: 8790, output: 37, ticks: 178_020_000)]
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.cost, 0.017802, accuracy: 1e-9)
        XCTAssertEqual(usage.turns, 1)
        XCTAssertEqual(usage.tokens, 8827)
    }

    func testPerModelSplitComesFromModelUsage() async throws {
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 300_000_000,
            models: [
                ModelFixture("grok-4.6-build", input: 1_000, output: 10, ticks: 200_000_000),
                ModelFixture("grok-4.3", input: 500, output: 5, ticks: 100_000_000),
            ]
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.models.map { $0.model }, ["Grok 4.6", "Grok 4.3"])
        XCTAssertEqual(usage.models[0].cost, 0.02, accuracy: 1e-9)
        XCTAssertEqual(usage.models[0].tokens, 1_010)
        XCTAssertEqual(usage.models[1].cost, 0.01, accuracy: 1e-9)
        XCTAssertEqual(usage.cost, 0.03, accuracy: 1e-9)
        // One prompt, two models — one turn, not two.
        XCTAssertEqual(usage.turns, 1)
    }

    func testAModelRowWithoutTicksInheritsTheTurnTotal() async throws {
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 500_000_000,
            models: [ModelFixture("grok-4.6-build", input: 1_000, output: 10, ticks: nil)]
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.cost, 0.05, accuracy: 1e-9)
        XCTAssertEqual(usage.models.first?.cost ?? 0, 0.05, accuracy: 1e-9)
    }

    func testATurnWithNoTicksAnywhereStillCountsItsTokens() async throws {
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: nil,
            models: [ModelFixture("grok-4.6-build", input: 1_000, output: 10, ticks: nil)]
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.turns, 1, "an unpriceable turn is still activity")
        XCTAssertEqual(usage.tokens, 1_010)
        // models.dev pricing never loads in this target, so there is no rate to fall
        // back to — $0 is the honest answer, dropping the turn would not be.
        XCTAssertEqual(usage.cost, 0, accuracy: 1e-12)
    }

    // MARK: - Line selection and dedup

    func testNoiseLinesAndDuplicateEventIDsAreIgnored() async throws {
        let e1 = turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 100_000_000,
            models: [ModelFixture("grok-4.6-build", input: 100, output: 1, ticks: 100_000_000)]
        )
        try write([
            noiseLine(secondsAgo: 700),
            recapLine(secondsAgo: 650),
            e1,
            e1, // a resumed session replays its own lines; the event counts once
            turnLine(
                eventID: "e2",
                secondsAgo: 500,
                ticks: 200_000_000,
                models: [ModelFixture("grok-4.6-build", input: 200, output: 2, ticks: 200_000_000)]
            ),
        ], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.turns, 2)
        XCTAssertEqual(usage.cost, 0.03, accuracy: 1e-9)
        XCTAssertEqual(usage.tokens, 303)
    }

    func testOnlyTheAppendedTailIsParsedOnASecondRefresh() async throws {
        let head = turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 100_000_000,
            models: [ModelFixture("grok-4.6-build", input: 100, output: 1, ticks: 100_000_000)]
        )
        try write([head], project: alphaDir)
        let aggregator = await loaded()

        // Byte-for-byte the same length, different event id: a re-read of the whole
        // file would count it as a third turn. An incremental parse never sees it.
        let rewrittenHead = turnLine(
            eventID: "eX",
            secondsAgo: 600,
            ticks: 100_000_000,
            models: [ModelFixture("grok-4.6-build", input: 100, output: 1, ticks: 100_000_000)]
        )
        XCTAssertEqual(rewrittenHead.utf8.count, head.utf8.count, "the rewrite must not shift any offset")
        try write([
            rewrittenHead,
            turnLine(
                eventID: "e2",
                secondsAgo: 500,
                ticks: 200_000_000,
                models: [ModelFixture("grok-4.6-build", input: 200, output: 2, ticks: 200_000_000)]
            ),
        ], project: alphaDir)
        await aggregator.refresh()

        let usage = await lastHour(aggregator)
        XCTAssertEqual(usage.turns, 2, "the rewritten head must not be parsed a second time")
        XCTAssertEqual(usage.cost, 0.03, accuracy: 1e-9)
    }

    // MARK: - Windows and projects

    func testWindowSumsOnlyTheTurnsInsideIt() async throws {
        try write([
            turnLine(
                eventID: "recent",
                secondsAgo: 600,
                ticks: 100_000_000,
                models: [ModelFixture("grok-4.6-build", input: 100, output: 1, ticks: 100_000_000)]
            ),
            turnLine(
                eventID: "old",
                secondsAgo: 3 * 3600,
                ticks: 900_000_000,
                models: [ModelFixture("grok-4.6-build", input: 900, output: 9, ticks: 900_000_000)]
            ),
        ], project: alphaDir)
        let aggregator = await loaded()

        let inside = await lastHour(aggregator)
        XCTAssertEqual(inside.turns, 1)
        XCTAssertEqual(inside.cost, 0.01, accuracy: 1e-9)

        let outside = await aggregator.usage(
            from: now.addingTimeInterval(-2 * 3600),
            to: now.addingTimeInterval(-3600)
        )
        XCTAssertTrue(outside.isEmpty)
        XCTAssertEqual(outside.cost, 0)
    }

    func testProjectNameComesFromThePercentDecodedDirectory() async throws {
        try write([turnLine(
            eventID: "a1",
            secondsAgo: 600,
            ticks: 300_000_000,
            models: [ModelFixture("grok-4.6-build", input: 300, output: 3, ticks: 300_000_000)]
        )], project: alphaDir)
        try write([turnLine(
            eventID: "b1",
            secondsAgo: 500,
            ticks: 100_000_000,
            models: [ModelFixture("grok-4.6-build", input: 100, output: 1, ticks: 100_000_000)]
        )], project: betaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.projects.map(\.displayName), [alphaName, betaName])
        XCTAssertEqual(usage.projects[0].totalCost, 0.03, accuracy: 1e-9)
        XCTAssertEqual(usage.projects[1].totalCost, 0.01, accuracy: 1e-9)
    }

    // MARK: - breakdown()

    func testBreakdownFillsTheShapeTheDashboardRenders() async throws {
        // A second before `now`, which sits at least an hour into the day, and the breakdown
        // asked as of that `now`: the turn and "today" fall on one day whenever the suite runs.
        try write([turnLine(
            eventID: "a1",
            secondsAgo: 1,
            ticks: 300_000_000,
            models: [ModelFixture("grok-4.6-build", input: 300, output: 3, ticks: 300_000_000)]
        )], project: alphaDir)
        try write([turnLine(
            eventID: "b1",
            secondsAgo: 2 * 24 * 3600,
            ticks: 100_000_000,
            models: [ModelFixture("grok-4.3", input: 100, output: 1, ticks: 100_000_000)]
        )], project: betaDir)

        let breakdown = await loaded().breakdown(now: now)
        XCTAssertEqual(breakdown.weekCost, 0.04, accuracy: 1e-9)
        XCTAssertEqual(breakdown.monthCost, 0.04, accuracy: 1e-9)
        XCTAssertEqual(breakdown.todayCost, 0.03, accuracy: 1e-9)
        XCTAssertEqual(breakdown.todayTurns, 1)
        XCTAssertEqual(breakdown.byModelToday.map { $0.model }, ["Grok 4.6"])
        XCTAssertEqual(breakdown.projectsWeek.map(\.displayName), [alphaName, betaName])
        // Two calendar days, each with its own family bucket.
        XCTAssertEqual(breakdown.daily.count, 2)
        XCTAssertEqual(breakdown.daily.last?.byFamily["grok-4.6"] ?? 0, 0.03, accuracy: 1e-9)
    }

    func testWeekCostMatchesTheBreakdown() async throws {
        try write([turnLine(
            eventID: "a1",
            secondsAgo: 600,
            ticks: 250_000_000,
            models: [ModelFixture("grok-4.6-build", input: 250, output: 2, ticks: 250_000_000)]
        )], project: alphaDir)

        let aggregator = await loaded()
        let week = await aggregator.weekCost(now: now)
        let breakdown = await aggregator.breakdown()
        XCTAssertEqual(week, 0.025, accuracy: 1e-9)
        XCTAssertEqual(week, breakdown.weekCost, accuracy: 1e-9)
    }

    // MARK: - Reconciling per-model and per-turn dollars

    func testAnUnpricedSplitIsSharedByTokenCount() async throws {
        // Neither row is priced, so the turn's own total is divided by token share:
        // 1000 of 1500 tokens takes two thirds of $0.03.
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 300_000_000,
            models: [
                ModelFixture("grok-4.6-build", input: 1_000, output: 0, ticks: nil),
                ModelFixture("grok-4.3", input: 500, output: 0, ticks: nil),
            ]
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.models.map { $0.model }, ["Grok 4.6", "Grok 4.3"])
        XCTAssertEqual(usage.models[0].cost, 0.02, accuracy: 1e-9)
        XCTAssertEqual(usage.models[1].cost, 0.01, accuracy: 1e-9)
        XCTAssertEqual(usage.cost, 0.03, accuracy: 1e-9)
    }

    func testAPricedSplitBeatsASmallerTurnTotal() async throws {
        // The per-model figures add up to more than the turn says. They are the more
        // specific number, so they stand — the turn total does not shrink them.
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 100_000_000,
            models: [
                ModelFixture("grok-4.6-build", input: 1_000, output: 0, ticks: 200_000_000),
                ModelFixture("grok-4.3", input: 500, output: 0, ticks: 100_000_000),
            ]
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.cost, 0.03, accuracy: 1e-9)
        XCTAssertEqual(usage.models[0].cost, 0.02, accuracy: 1e-9)
        XCTAssertEqual(usage.models[1].cost, 0.01, accuracy: 1e-9)
    }

    func testSpendTheSplitDoesNotAccountForLandsOnTheBiggestRow() async throws {
        // The turn cost $0.04 but the per-model rows only explain $0.03. The difference
        // used to be dropped, so the turn read cheaper than the CLI's own figure.
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 400_000_000,
            models: [
                ModelFixture("grok-4.6-build", input: 1_000, output: 0, ticks: 200_000_000),
                ModelFixture("grok-4.3", input: 500, output: 0, ticks: 100_000_000),
            ]
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.cost, 0.04, accuracy: 1e-9, "the turn's own total is the truth")
        XCTAssertEqual(usage.models[0].model, "Grok 4.6")
        XCTAssertEqual(usage.models[0].cost, 0.03, accuracy: 1e-9)
        XCTAssertEqual(usage.models[1].cost, 0.01, accuracy: 1e-9)
        XCTAssertEqual(usage.models.count, 2, "no phantom 'unknown' model in the breakdown")
    }

    func testZeroTicksMeanUnpricedNotFree() async throws {
        // A CLI build that writes the field but leaves it at zero used to mark the row
        // priced at $0 and skip the models.dev fallback entirely — a whole session of
        // work reported as costing nothing.
        ModelPricing.updateDynamic([
            "grok-4.6": ModelPrice(
                inputPerM: 2, outputPerM: 6, cacheReadPerM: 0.5,
                cacheCreate5mPerM: 0, cacheCreate1hPerM: 0
            )
        ])
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 0,
            models: [ModelFixture("grok-4.6-build", input: 1_000_000, output: 0, ticks: 0)]
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.cost, 2.0, accuracy: 1e-9, "a million input tokens at $2/M")
    }

    // MARK: - Fields the CLI doesn't always write

    /// A `turn_completed` line assembled from raw fragments, for shapes the typed
    /// builder above can't express — a missing field, an empty split.
    private func rawTurnLine(timestampField: String?, usage: String, meta: String) -> String {
        let ts = timestampField.map { "\"timestamp\":\($0)," } ?? ""
        return """
        {\(ts)"method":"_x.ai/session/update","params":{"sessionId":"s-1",\
        "update":{"sessionUpdate":"turn_completed","usage":{\(usage)}},"_meta":{\(meta)}}}
        """
    }

    func testTheAgentTimestampStandsInForAMissingOuterOne() async throws {
        let ms = Int(now.addingTimeInterval(-600).timeIntervalSince1970 * 1000)
        try write([rawTurnLine(
            timestampField: nil,
            usage: #""inputTokens":100,"outputTokens":1,"totalTokens":101,"costUsdTicks":100000000"#,
            meta: #""eventId":"m1","agentTimestampMs":\#(ms)"#
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.turns, 1)
        XCTAssertEqual(usage.cost, 0.01, accuracy: 1e-9)
    }

    func testALineWithNoTimeAtAllIsDropped() async throws {
        try write([rawTurnLine(
            timestampField: nil,
            usage: #""inputTokens":100,"outputTokens":1,"totalTokens":101,"costUsdTicks":100000000"#,
            meta: #""eventId":"m1""#
        )], project: alphaDir)

        let breakdown = await loaded().breakdown(now: now)
        XCTAssertEqual(breakdown.weekCost, 0, "a turn with no time has no place in any window")
    }

    func testWithoutAnEventIdIdentityFallsBackToTheTurnsContent() async throws {
        let seconds = Int(now.addingTimeInterval(-600).timeIntervalSince1970)
        let sameContent = #""inputTokens":100,"outputTokens":1,"totalTokens":101,"costUsdTicks":100000000"#
        let otherContent = #""inputTokens":200,"outputTokens":2,"totalTokens":202,"costUsdTicks":200000000"#
        try write([
            rawTurnLine(timestampField: "\(seconds)", usage: sameContent, meta: ""),
            rawTurnLine(timestampField: "\(seconds)", usage: sameContent, meta: ""),
            rawTurnLine(timestampField: "\(seconds)", usage: otherContent, meta: ""),
        ], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.turns, 2, "identical content is one event; different content is not")
        XCTAssertEqual(usage.cost, 0.03, accuracy: 1e-9)
    }

    func testATurnWithoutAModelSplitIsBilledToAGenericGrokRow() async throws {
        let seconds = Int(now.addingTimeInterval(-600).timeIntervalSince1970)
        try write([rawTurnLine(
            timestampField: "\(seconds)",
            usage: #""inputTokens":100,"outputTokens":1,"totalTokens":101,"costUsdTicks":100000000"#,
            meta: #""eventId":"nosplit""#
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.models.map { $0.model }, ["Grok"])
        XCTAssertEqual(usage.cost, 0.01, accuracy: 1e-9)
        XCTAssertEqual(usage.tokens, 101)
    }

    func testAZeroTotalFallsBackToInputPlusOutput() async throws {
        let seconds = Int(now.addingTimeInterval(-600).timeIntervalSince1970)
        try write([rawTurnLine(
            timestampField: "\(seconds)",
            usage: #""inputTokens":100,"outputTokens":7,"totalTokens":0,"costUsdTicks":100000000"#,
            meta: #""eventId":"zerototal""#
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.tokens, 107)
    }

    func testAnEmptyLogRootProducesNothing() async throws {
        let aggregator = await loaded()
        let breakdown = await aggregator.breakdown()
        let usage = await lastHour(aggregator)

        XCTAssertEqual(breakdown.weekCost, 0)
        XCTAssertTrue(breakdown.projectsWeek.isEmpty)
        XCTAssertTrue(usage.isEmpty)
    }

    // MARK: - Token breakdown

    func testFreshInputIsTheDifferenceAndThereAreNoCategoryDollars() async throws {
        // The CLI's `inputTokens` INCLUDES the cached read — unlike Claude's, which is
        // the uncached part already. Fresh input is the difference, or the two would
        // double-count the same context.
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 178_020_000,
            models: [ModelFixture(
                "grok-4.6-build", input: 8_790, output: 37, cachedRead: 6_000,
                ticks: 178_020_000
            )]
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        let model = try XCTUnwrap(usage.models.first)
        XCTAssertEqual(model.breakdown.input, 2_790)
        XCTAssertEqual(model.breakdown.cacheRead, 6_000)
        XCTAssertEqual(model.breakdown.output, 37)
        XCTAssertEqual(model.breakdown.cacheWrite, 0)
        XCTAssertEqual(model.breakdown.thinking, 0, "this turn reported no reasoning tokens")
        XCTAssertNil(model.breakdown.cost, "the CLI prices a whole turn; there is no per-category rate")
        XCTAssertNil(usage.breakdown.cost)
        XCTAssertEqual(usage.breakdown.input, 2_790)
        XCTAssertEqual(usage.breakdown.cacheRead, 6_000)
        // The dollars still come from the CLI's own ticks, untouched by any of this.
        XCTAssertEqual(usage.cost, 0.017802, accuracy: 1e-9)
    }

    func testTheHeadlineTotalStaysTheCLIsEvenWhenTheSplitDisagrees() async throws {
        // `cacheCreationTokens` is reported alongside and is not inside the CLI's
        // `totalTokens`, so the split sums higher. The headline is the CLI's figure;
        // the split is the split.
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 100_000_000,
            models: [ModelFixture(
                "grok-4.6-build", input: 1_000, output: 10, cachedRead: 400,
                cacheCreation: 250, ticks: 100_000_000
            )]
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        let model = try XCTUnwrap(usage.models.first)
        XCTAssertEqual(usage.tokens, 1_010, "the CLI's own totalTokens")
        XCTAssertEqual(model.tokens, 1_010)
        XCTAssertEqual(model.breakdown.input, 600)
        XCTAssertEqual(model.breakdown.cacheWrite5m, 250)
        XCTAssertEqual(model.breakdown.cacheWrite1h, 0, "the CLI reports one cache-write figure")
        XCTAssertEqual(model.breakdown.total, 1_260, "the parts, which need not match the headline")
        XCTAssertEqual(usage.breakdown.total, 1_260)
        XCTAssertEqual(usage.tokens, 1_010, "and the headline does not follow the parts")
    }

    func testTheDashboardShapeCarriesTheSplitPerModelAndPerDay() async throws {
        // A second before `now`, which sits at least an hour into the day, and the breakdown
        // asked as of that `now`: the turn and "today" fall on one day whenever the suite runs.
        try write([turnLine(
            eventID: "a1",
            secondsAgo: 1,
            ticks: 300_000_000,
            models: [ModelFixture(
                "grok-4.6-build", input: 300, output: 3, cachedRead: 100,
                cacheCreation: 50, ticks: 300_000_000
            )]
        )], project: alphaDir)

        let breakdown = await loaded().breakdown(now: now)
        XCTAssertEqual(breakdown.todayTokenBreakdown.input, 200)
        XCTAssertEqual(breakdown.todayTokenBreakdown.cacheRead, 100)
        XCTAssertEqual(breakdown.todayTokenBreakdown.cacheWrite, 50)
        XCTAssertEqual(breakdown.todayTokenBreakdown.output, 3)
        XCTAssertNil(breakdown.todayTokenBreakdown.cost)
        XCTAssertEqual(breakdown.todayTokens, 303, "still the CLI's totalTokens")

        let model = try XCTUnwrap(breakdown.byModelToday.first)
        XCTAssertEqual(model.model, "Grok 4.6")
        XCTAssertEqual(model.breakdown.input, 200)
        XCTAssertEqual(model.breakdown.cacheWrite, 50)
        XCTAssertNil(model.breakdown.cost)

        let day = try XCTUnwrap(breakdown.daily.last)
        XCTAssertEqual(day.tokens.input, 200)
        XCTAssertEqual(day.tokens.cacheRead, 100)
        XCTAssertEqual(day.totalTokens, 303)
        XCTAssertNil(day.tokens.cost)
    }

    // MARK: - Reasoning and the turn's own total

    func testReasoningTokensBecomeTheThinkingBucketWithoutJoiningTheTotal() async throws {
        // The CLI does log a reasoning split; reading it as always-zero threw away the
        // one figure that explains a big output. It is a subset of `outputTokens`, so
        // it must never widen the total.
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 100_000_000,
            models: [ModelFixture(
                "grok-4.6-build", input: 1_000, output: 800, cachedRead: 400,
                reasoning: 620, ticks: 100_000_000
            )]
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        let model = try XCTUnwrap(usage.models.first)
        XCTAssertEqual(model.breakdown.thinking, 620)
        XCTAssertEqual(model.breakdown.output, 800, "thinking is inside output, not beside it")
        XCTAssertEqual(model.breakdown.total, 1_800, "600 fresh + 400 cached + 800 out")
        XCTAssertEqual(usage.breakdown.thinking, 620)
        XCTAssertEqual(usage.tokens, 1_800, "the CLI's own totalTokens, thinking excluded")
    }

    func testAMissingReasoningCountIsZeroRatherThanADroppedTurn() async throws {
        let ts = Int(now.addingTimeInterval(-600).timeIntervalSince1970)
        let line = """
        {"timestamp":\(ts),"method":"_x.ai/session/update","params":{"sessionId":"s",\
        "update":{"sessionUpdate":"turn_completed","usage":{"inputTokens":1000,\
        "outputTokens":50,"totalTokens":1050,"cachedReadTokens":0,"cacheCreationTokens":0,\
        "costUsdTicks":100000000,"modelUsage":{"grok-4.6-build":{"inputTokens":1000,\
        "outputTokens":50,"totalTokens":1050,"costUsdTicks":100000000}}}},\
        "_meta":{"eventId":"e-noreasoning","agentTimestampMs":\(ts * 1000)}}}
        """
        try write([line], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.turns, 1, "a build that logs no reasoning field still logs a turn")
        XCTAssertEqual(usage.breakdown.thinking, 0)
        XCTAssertEqual(usage.tokens, 1_050)
    }

    func testTheTurnsOwnTotalIsTheHeadlineWhenItDisagreesWithTheModelRows() async throws {
        // The CLI bills a turn as a whole and can charge for model calls its `modelUsage`
        // map never breaks out, so the turn's own `totalTokens` is the authority for the
        // headline. Summing the rows instead loses whatever it didn't itemize.
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 100_000_000,
            models: [ModelFixture("grok-4.6-build", input: 1_000, output: 10, ticks: 100_000_000)],
            total: 4_321
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.tokens, 4_321, "the turn's own figure, not the 1_010 the rows add to")
        XCTAssertEqual(usage.models.first?.tokens, 1_010, "the per-model row keeps its own count")
        XCTAssertEqual(usage.breakdown.total, 1_010, "and so does the split")
    }

    func testAZeroTurnTotalFallsBackToTheModelRows() async throws {
        try write([turnLine(
            eventID: "e1",
            secondsAgo: 600,
            ticks: 100_000_000,
            models: [ModelFixture("grok-4.6-build", input: 1_000, output: 10, ticks: 100_000_000)],
            total: 0
        )], project: alphaDir)

        let usage = await lastHour(loaded())
        XCTAssertEqual(usage.tokens, 1_010, "a zero total prices nothing; the rows do")
    }

    // MARK: - Retention: a year of day totals

    /// Where `write` put a session's log — the aggregator keys its offsets by this
    /// path, and the mtime tests have to reach it.
    private func updatesURL(project: String, session: String = "session-uuid") -> URL {
        root
            .appendingPathComponent(project, isDirectory: true)
            .appendingPathComponent(session, isDirectory: true)
            .appendingPathComponent("updates.jsonl")
    }

    /// A session log nobody has appended to since spring still owns its day on the
    /// Activity grid: the first scan must parse it rather than skip it forever.
    func testASessionUntouchedForTwoHundredDaysStillReachesTheDailyTotals() async throws {
        let old: Double = 200 * 24 * 3600
        try write([turnLine(
            eventID: "old-1",
            secondsAgo: old,
            ticks: 200_000_000,
            models: [ModelFixture("grok-4.6-build", input: 1_000, output: 10, ticks: 200_000_000)]
        )], project: alphaDir)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-old)],
            ofItemAtPath: updatesURL(project: alphaDir).path
        )

        let breakdown = await loaded().breakdown(now: now)
        let expectedDay = Calendar.current.startOfDay(for: now.addingTimeInterval(-old))

        XCTAssertEqual(breakdown.daily.map(\.day), [expectedDay])
        XCTAssertEqual(breakdown.daily.first?.totalCost ?? 0, 0.02, accuracy: 1e-9)
    }

    /// One file, written this minute, carrying both turns: the mtime window lets it
    /// through and only `dayRetention` decides which day survives.
    func testADayOlderThanAYearIsPruned() async throws {
        let kept: Double = 200 * 24 * 3600
        let dropped: Double = 400 * 24 * 3600
        try write([
            turnLine(
                eventID: "kept",
                secondsAgo: kept,
                ticks: 200_000_000,
                models: [ModelFixture("grok-4.6-build", input: 1_000, output: 10, ticks: 200_000_000)]
            ),
            turnLine(
                eventID: "dropped",
                secondsAgo: dropped,
                ticks: 500_000_000,
                models: [ModelFixture("grok-4.6-build", input: 2_000, output: 20, ticks: 500_000_000)]
            ),
        ], project: alphaDir)

        let breakdown = await loaded().breakdown(now: now)
        let keptDay = Calendar.current.startOfDay(for: now.addingTimeInterval(-kept))

        XCTAssertEqual(breakdown.daily.map(\.day), [keptDay], "four hundred days is past the year")
        XCTAssertEqual(breakdown.daily.first?.totalCost ?? 0, 0.02, accuracy: 1e-9)
    }

    // MARK: - Re-pricing (spec 2026-09-24-2.7.0-hardening § Design, Accounting → Pricing)

    /// A CLI build that logs no `costUsdTicks` is priced from the table; one read before
    /// the table knew its model counted $0 until a relaunch.
    func testATurnPricedFromTheTableFollowsATableThatArrivesLate() async throws {
        try write([turnLine(
            eventID: "e-late-table",
            secondsAgo: 600,
            ticks: nil,
            models: [ModelFixture("grok-4.6-build", input: 1_000_000, output: 0, ticks: nil)]
        )], project: alphaDir)
        let aggregator = GrokUsageAggregator(rootURL: root)
        await aggregator.refresh()
        let before = await lastHour(aggregator)
        XCTAssertEqual(before.cost, 0, accuracy: 1e-9, "no ticks and no rate yet")

        ModelPricing.updateDynamic([
            "grok-4.6": ModelPrice(
                inputPerM: 2, outputPerM: 6, cacheReadPerM: 0.5,
                cacheCreate5mPerM: 0, cacheCreate1hPerM: 0
            )
        ])
        await aggregator.refresh()

        let after = await lastHour(aggregator)
        XCTAssertEqual(after.cost, 2.0, accuracy: 1e-9, "a million input tokens at $2/M")
        XCTAssertEqual(after.models.first?.cost ?? 0, 2.0, accuracy: 1e-9)
        let week = await aggregator.weekCost(now: now)
        XCTAssertEqual(week, 2.0, accuracy: 1e-9)
    }

    /// `costUsdTicks` is the figure `grok` itself shows the user; a table change never
    /// moves it.
    func testTheCLIsOwnDollarsDoNotMoveWithTheTable() async throws {
        try write([turnLine(
            eventID: "e-ticked",
            secondsAgo: 600,
            ticks: 100_000_000,
            models: [ModelFixture("grok-4.6-build", input: 1_000_000, output: 0, ticks: 100_000_000)]
        )], project: alphaDir)
        let aggregator = GrokUsageAggregator(rootURL: root)
        await aggregator.refresh()

        ModelPricing.updateDynamic([
            "grok-4.6": ModelPrice(
                inputPerM: 2, outputPerM: 6, cacheReadPerM: 0.5,
                cacheCreate5mPerM: 0, cacheCreate1hPerM: 0
            )
        ])
        await aggregator.refresh()

        let usage = await lastHour(aggregator)
        XCTAssertEqual(usage.cost, 0.01, accuracy: 1e-9, "the CLI's $0.01, not the table's $2")
    }

    // MARK: - Calendar (spec 2026-09-24-2.7.0-hardening § Design, Accounting → Time zone)

    /// A zone twelve hours from this Mac's, so its day and `Calendar.current`'s never
    /// start at the same hour.
    private var farCalendar: Calendar {
        let machine = TimeZone.current.secondsFromGMT()
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: machine >= 0 ? machine - 12 * 3600 : machine + 12 * 3600)!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }

    func testTodayAndTheDailyRowsAreTheInjectedCalendarsDays() async throws {
        let cal = farCalendar
        // Two hours into the far zone's latest day to have begun, and a turn an hour
        // before that day started.
        var dayNow = cal.startOfDay(for: now).addingTimeInterval(2 * 3600)
        if dayNow > now { dayNow = dayNow.addingTimeInterval(-86_400) }
        let turnAt = dayNow.addingTimeInterval(-3 * 3600)
        try write([turnLine(
            eventID: "e-before-midnight",
            secondsAgo: now.timeIntervalSince(turnAt),
            ticks: 100_000_000,
            models: [ModelFixture("grok-4.6-build", input: 100, output: 10, ticks: 100_000_000)]
        )], project: alphaDir)

        let aggregator = GrokUsageAggregator(rootURL: root, calendar: cal)
        await aggregator.refresh()
        let breakdown = await aggregator.breakdown(now: dayNow)

        XCTAssertEqual(breakdown.todayTurns, 0, "an hour before this calendar's midnight is yesterday")
        XCTAssertEqual(breakdown.todayCost, 0, accuracy: 1e-9)
        XCTAssertEqual(breakdown.weekCost, 0.01, accuracy: 1e-9)
        XCTAssertEqual(breakdown.daily.map(\.day), [cal.startOfDay(for: turnAt)])
    }

    // MARK: - Dates outside real time (spec 2026-12-23 backlog closure § P3, A)

    /// A damaged line can carry any number for its time. One no integer holds stopped the app at
    /// every scan (it goes into the id of a line without one), and one far ahead counted as
    /// today's for good.
    func testATurnDatedOutsideRealTimeAddsNothingToAnyDay() async throws {
        let usage = #""inputTokens":100,"outputTokens":1,"totalTokens":101,"costUsdTicks":100000000"#
        let twoDaysAhead = Int(Date().addingTimeInterval(2 * 86_400).timeIntervalSince1970)
        try write([
            rawTurnLine(timestampField: "1e19", usage: usage, meta: ""),
            rawTurnLine(timestampField: "-1e19", usage: usage, meta: ""),
            rawTurnLine(timestampField: "1e300", usage: usage, meta: #""eventId":"huge""#),
            rawTurnLine(timestampField: "0", usage: usage, meta: #""eventId":"zero""#),
            rawTurnLine(timestampField: "\(twoDaysAhead)", usage: usage, meta: #""eventId":"ahead""#),
            rawTurnLine(timestampField: nil, usage: usage, meta: #""eventId":"ms","agentTimestampMs":1e22"#),
            turnLine(
                eventID: "good", secondsAgo: 600, ticks: 200_000_000,
                models: [ModelFixture("grok-4.6-build", input: 200, output: 2, ticks: 200_000_000)]
            ),
        ], project: alphaDir)

        let aggregator = await loaded()
        let breakdown = await aggregator.breakdown(now: now)

        XCTAssertEqual(breakdown.daily.map(\.turns), [1], "one day, one turn")
        XCTAssertEqual(breakdown.todayTurns, 1)
        XCTAssertEqual(breakdown.todayCost, 0.02, accuracy: 1e-9)
        XCTAssertEqual(breakdown.monthCost, 0.02, accuracy: 1e-9)
        let week = await aggregator.weekCost(now: now)
        XCTAssertEqual(week, 0.02, accuracy: 1e-9)
    }

    func testATurnExactlyAtEitherBoundIsCounted() {
        let now = Date(timeIntervalSince1970: 1_788_693_600)
        let firstOf2000 = Date(timeIntervalSince1970: 946_684_800)
        for counted in [firstOf2000, now, now.addingTimeInterval(86_400)] {
            XCTAssertTrue(GrokUsageAggregator.isRealTime(counted, now: now), "\(counted)")
        }
        for skipped in [
            firstOf2000.addingTimeInterval(-1), now.addingTimeInterval(86_401),
            Date(timeIntervalSince1970: 1e19), Date(timeIntervalSince1970: -1e19),
        ] {
            XCTAssertFalse(GrokUsageAggregator.isRealTime(skipped, now: now), "\(skipped.timeIntervalSince1970)")
        }
    }
}
