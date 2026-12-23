import XCTest
@testable import Omelette

/// Spec § 3 and § Facts: a chat's name is Codex's own `thread_name` when it has one,
/// and the first thing the user actually typed when it does not. The index fixture is
/// the shape of this Mac's `~/.codex/session_index.jsonl`, including the two-names-for
/// -one-id case Codex writes when it renames a thread three seconds after opening it.
final class CodexSessionNamesTests: XCTestCase {
    private var root: URL!
    private var tree: CodexTree!
    private let now: Date = {
        let real = Date()
        return max(real, Calendar.current.startOfDay(for: real).addingTimeInterval(3600))
    }()
    private let cwd = "/tmp/Codex Fixtures/alpha app"
    private let model = "gpt-5.6-terra"
    private let sessionID = "01a066cb-03db-7df0-b2da-077f9731adfd"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexSessionNamesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        tree = try CodexTree(under: root)
        ModelPricing.updateDynamic([
            "gpt-5.6": ModelPrice(
                inputPerM: 1.25, outputPerM: 10, cacheReadPerM: 0.125,
                cacheCreate5mPerM: 1.5625, cacheCreate1hPerM: 2.5
            )
        ])
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        ModelPricing.updateDynamic([:])
    }

    private func at(_ secondsAgo: Double) -> Date { now.addingTimeInterval(-secondsAgo) }

    private func loaded() async -> CodexUsageAggregator {
        let aggregator = tree.aggregator()
        await aggregator.refresh()
        return aggregator
    }

    private func sessions(_ aggregator: CodexUsageAggregator) async -> [SessionSummary] {
        await aggregator.sessions(from: at(2 * 24 * 3600), to: now)
    }

    /// A chat with one response and, optionally, some user-role records before it.
    private func writeChat(id: String = "01a066cb-03db-7df0-b2da-077f9731adfd",
                           prompts: [String] = []) throws {
        try tree.writeRollout([
            CodexRollout.sessionMeta(sessionID: id, cwd: cwd, at: at(900)),
            CodexRollout.turnContext(model: model, cwd: cwd, at: at(890)),
        ] + prompts + [
            CodexRollout.record(at: at(600), threadID: id, responseID: "resp_a",
                                input: 1_000, cached: 400, output: 100, reasoning: 30),
        ], named: "rollout-2026-09-03T13-23-00-\(id).jsonl")
    }

    // MARK: - The index

    func testTheLatestUpdatedAtWinsWhenAnIDIsNamedTwice() {
        let data = Data((
            CodexRollout.indexLine(id: "a", name: "Привет!",
                                   updatedAt: "2026-09-03T10:23:19.280344Z") + "\n" +
            CodexRollout.indexLine(id: "a", name: "Ответить на приветствие",
                                   updatedAt: "2026-09-03T10:23:22.428869Z") + "\n" +
            CodexRollout.indexLine(id: "b", name: "Weekly market recap",
                                   updatedAt: "2026-08-06T11:30:23.87649Z") + "\n"
        ).utf8)

        let names = CodexUsageAggregator.parseIndex(data)
        XCTAssertEqual(names["a"], "Ответить на приветствие")
        XCTAssertEqual(names["b"], "Weekly market recap", "five fractional digits parse too")
        XCTAssertNil(names["c"])
    }

    func testAnOlderLineAfterANewerOneDoesNotWin() {
        let data = Data((
            CodexRollout.indexLine(id: "a", name: "New", updatedAt: "2026-09-03T10:23:22.428869Z") + "\n" +
            CodexRollout.indexLine(id: "a", name: "Old", updatedAt: "2026-09-03T10:23:19.280344Z") + "\n"
        ).utf8)
        XCTAssertEqual(CodexUsageAggregator.parseIndex(data)["a"], "New")
    }

    func testAnUnreadableOrEmptyIndexNamesNothing() {
        XCTAssertTrue(CodexUsageAggregator.parseIndex(nil).isEmpty)
        XCTAssertTrue(CodexUsageAggregator.parseIndex(Data()).isEmpty)
        XCTAssertTrue(CodexUsageAggregator.parseIndex(Data("not json\n".utf8)).isEmpty)
    }

    /// Spec 2026-12-23 features 4.5 § F4: `thread_name` was kept as Codex wrote it.
    func testAThreadNameIsCleanedCutAndDroppedWhenItShowsNothing() {
        let written = "2026-09-03T10:23:19.280344Z"
        let names = CodexUsageAggregator.parseIndex(Data((
            CodexRollout.indexLine(id: "a", name: "Fix\\u202e the\\n ring", updatedAt: written) + "\n" +
            CodexRollout.indexLine(id: "b", name: "\\u200b", updatedAt: written) + "\n" +
            CodexRollout.indexLine(id: "c", name: String(repeating: "a", count: 200), updatedAt: written) + "\n"
        ).utf8))
        XCTAssertEqual(names["a"], "Fix the ring")
        XCTAssertNil(names["b"], "the first prompt names it, as for a thread with no name")
        XCTAssertEqual(names["c"], String(repeating: "a", count: 79) + "…")
    }

    func testTheIndexNamesTheChat() async throws {
        try writeChat()
        try tree.writeIndex([
            CodexRollout.indexLine(id: sessionID, name: "Привет!",
                                   updatedAt: "2026-09-03T10:23:19.280344Z"),
            CodexRollout.indexLine(id: sessionID, name: "Ответить на приветствие",
                                   updatedAt: "2026-09-03T10:23:22.428869Z"),
        ])

        let found = await sessions(loaded())
        let s = try XCTUnwrap(found.first)
        XCTAssertEqual(s.title, "Ответить на приветствие")
    }

    func testTheIndexIsNotRereadWhileItsSizeAndMtimeAreUnchanged() async throws {
        try writeChat()
        // A whole-second timestamp, stamped on both writes rather than read back and
        // restored: the file system keeps an mtime to the nanosecond, and a `Date` that
        // has been through it once does not necessarily land on the same nanosecond
        // when it is written back — which the gate, comparing exactly, would read as a
        // change.
        let pinned = Date(timeIntervalSince1970: 1_788_700_000)
        try tree.writeIndex([
            CodexRollout.indexLine(id: sessionID, name: "Alpha",
                                   updatedAt: "2026-09-03T10:23:19.280344Z"),
        ])
        try FileManager.default.setAttributes([.modificationDate: pinned],
                                              ofItemAtPath: tree.index.path)
        let aggregator = await loaded()
        var found = await sessions(aggregator)
        XCTAssertEqual(found.first?.title, "Alpha")

        // Same byte length, same timestamp: nothing the gate can see has moved.
        try tree.writeIndex([
            CodexRollout.indexLine(id: sessionID, name: "Bravo",
                                   updatedAt: "2026-09-03T10:23:19.280344Z"),
        ])
        try FileManager.default.setAttributes([.modificationDate: pinned],
                                              ofItemAtPath: tree.index.path)
        await aggregator.refresh()
        found = await sessions(aggregator)
        XCTAssertEqual(found.first?.title, "Alpha", "not re-read")

        // Touch it and the new name arrives.
        try FileManager.default.setAttributes([.modificationDate: pinned.addingTimeInterval(60)],
                                              ofItemAtPath: tree.index.path)
        await aggregator.refresh()
        found = await sessions(aggregator)
        XCTAssertEqual(found.first?.title, "Bravo")
    }

    // MARK: - The first-prompt fallback

    func testAChatMissingFromTheIndexIsNamedByItsFirstUserMessage() async throws {
        // `codex exec` sessions are never in the index.
        try writeChat(prompts: [
            CodexRollout.userMessage(at: at(880), text: "# AGENTS.md instructions\n<INSTRUCTIONS>",
                                     kinds: ["agents_md.instructions", "environments.environment_context"]),
            CodexRollout.userMessage(at: at(870), text: "Привет! Сделай это)", kinds: ["user.text"]),
            CodexRollout.userMessage(at: at(860), text: "Это для всего теперь?", kinds: ["user.text"]),
        ])

        let found = await sessions(loaded())
        let s = try XCTUnwrap(found.first)
        XCTAssertEqual(s.title, "Привет! Сделай это)", "the FIRST user.text, not the last")
    }

    func testTheIndexBeatsTheFirstPrompt() async throws {
        try writeChat(prompts: [
            CodexRollout.userMessage(at: at(870), text: "Привет! Сделай это)", kinds: ["user.text"]),
        ])
        try tree.writeIndex([
            CodexRollout.indexLine(id: sessionID, name: "Включить экспериментальный режим",
                                   updatedAt: "2026-09-06T09:13:03.739149Z"),
        ])

        let found = await sessions(loaded())
        let s = try XCTUnwrap(found.first)
        XCTAssertEqual(s.title, "Включить экспериментальный режим")
    }

    func testAUserRecordWithNoKindsIsSkippedWhenItOpensWithAngleBracketOrHash() async throws {
        try writeChat(prompts: [
            CodexRollout.userMessage(at: at(884), text: "<environment_context>cwd</environment_context>",
                                     kinds: nil),
            CodexRollout.userMessage(at: at(882), text: "# AGENTS.md instructions", kinds: nil),
            CodexRollout.userMessage(at: at(880), text: "Fix the installer", kinds: nil),
        ])

        let found = await sessions(loaded())
        let s = try XCTUnwrap(found.first)
        XCTAssertEqual(s.title, "Fix the installer")
    }

    func testAChatWithNothingToNameItKeepsANilTitle() async throws {
        try writeChat()

        let found = await sessions(loaded())
        let s = try XCTUnwrap(found.first)
        XCTAssertNil(s.title, "the UI falls back to project + date")
    }

    func testASubAgentsTaskPromptNeverNamesTheChat() async throws {
        // A sub-agent's own log opens with the task it was handed. That is not what the
        // user typed, and the parent's name — or nothing — is the honest answer.
        let agentThread = "01a066c9-44b9-72a1-9320-46f72a29c716"
        try writeChat()
        try tree.writeRollout([
            CodexRollout.subagentMeta(sessionID: sessionID, threadID: agentThread,
                                      parentThreadID: sessionID, nickname: "Bacon",
                                      agentPath: "/root/installer_review", cwd: cwd, at: at(800)),
            CodexRollout.turnContext(model: model, cwd: cwd, at: at(790)),
            CodexRollout.userMessage(at: at(780), text: "Review the installer diff",
                                     kinds: ["user.text"]),
            CodexRollout.record(at: at(700), threadID: agentThread, sessionID: sessionID,
                                responseID: "resp_b",
                                input: 500, cached: 0, output: 50, reasoning: 0),
        ], named: "rollout-2026-09-03T13-24-00-\(agentThread).jsonl")

        let found = await sessions(loaded())
        let s = try XCTUnwrap(found.first)
        XCTAssertNil(s.title)
        XCTAssertEqual(s.agents.count, 1)
    }

    func testAPromptIsWhitespaceCollapsedAndCutAtEightyCharacters() {
        XCTAssertEqual(
            CodexUsageAggregator.promptTitle("  Fix\n\tthe   installer  "),
            "Fix the installer"
        )
        let long = String(repeating: "a", count: 100)
        XCTAssertEqual(
            CodexUsageAggregator.promptTitle(long),
            String(repeating: "a", count: 80) + "…"
        )
        XCTAssertNil(CodexUsageAggregator.promptTitle("   \n  "))
    }

    // MARK: - The name of a live row

    /// The name a live row gets for a chat whose log holds `prompt` and which the index calls
    /// `thread`, both with JSON's escapes: a prompt holds a tab as backslash and t.
    private func rowName(thread: String, prompt: String) async throws -> String? {
        let line = CodexRollout.userMessage(at: at(870), text: "PROMPT", kinds: ["user.text"])
        try writeChat(prompts: [line.replacingOccurrences(of: "PROMPT", with: prompt)])
        try tree.writeIndex([
            CodexRollout.indexLine(id: sessionID, name: thread, updatedAt: "2026-09-03T10:23:19.280344Z"),
        ])
        return await loaded().chatNames()[sessionID]?.generated
    }

    /// Spec 2026-12-23 features 4.5 § F4: a name that is the opening of the first prompt is no name,
    /// whatever was pasted into that prompt.
    func testAPromptsOpeningIsNoNameWhateverStandsBetweenItsWords() async throws {
        var shown: [String] = []
        for (what, opening) in [
            ("a zero-width space", "read the \\u200b ledger"),
            ("a soft hyphen", "read the \\u00ad ledger"),
            ("a byte-order mark", "read the \\ufeff ledger"),
            ("a tab and a line break", "read\\tthe\\n\\nledger"),
            ("an invisible character between two line breaks", "read the\\n\\u200b\\nledger"),
            ("a control character", "read the \\u0007 ledger"),
            ("a blank Braille pattern", "read the \\u2800 ledger"),
        ] {
            let prompt = opening + " and say what is left"
            for thread in [opening + "…", opening + "...", prompt] {
                if let name = try await rowName(thread: thread, prompt: prompt) { shown.append("\(what): \(name)") }
            }
        }
        XCTAssertEqual(shown, [])
    }

    /// The title History shows is the prompt cut at eighty characters, the invisible ones counted.
    func testInvisibleCharactersDoNotPushThePromptOutOfTheComparison() async throws {
        let opening = String(repeating: "\\u200b", count: 60) + "read the ledger and say what is left"
        let name = try await rowName(thread: opening + "…", prompt: opening + " of it")
        XCTAssertNil(name)
    }

    func testACutInTheBlankLinesAfterThePromptIsStillThePrompt() async throws {
        let name = try await rowName(thread: "read the ledger\\n\\n…", prompt: "read the ledger\\n\\n\\n\\n")
        XCTAssertNil(name)
    }

    /// A cut can leave an emoji without the rest of its sequence, or a letter without its accent.
    func testACutInsideAnEmojiIsStillThePrompt() async throws {
        let name = try await rowName(thread: "fix 👩…", prompt: "fix 👩\\u200d💻 the login")
        XCTAssertNil(name)
    }

    func testACutBetweenALetterAndItsMarkIsStillThePrompt() async throws {
        let name = try await rowName(thread: "fix the cafe…", prompt: "fix the cafe\\u0301 menu")
        XCTAssertNil(name)
    }

    /// "é" is one scalar, or an "e" and a combining accent: the same letter to a reader. A name
    /// written one way is the opening of a prompt written the other, cut inside the letter or not.
    func testALetterWrittenTwoWaysIsStillThePrompt() async throws {
        for (thread, prompt) in [
            ("fix the caf\\u00e9…", "fix the cafe\\u0301 menu today"),
            ("fix the cafe\\u0301…", "fix the caf\\u00e9 menu today"),
            ("fix the cafe…", "fix the caf\\u00e9 menu today"),
        ] {
            let name = try await rowName(thread: thread, prompt: prompt)
            XCTAssertNil(name, thread)
        }
    }

    /// Decomposing sorts a letter's accents, so a name cut between two of them that were typed in
    /// another order is the prompt's opening only as it was written.
    func testANameCutBetweenTwoAccentsOfALetterIsStillThePrompt() async throws {
        let name = try await rowName(thread: "x\\u0315…", prompt: "x\\u0315\\u0300y and the rest")
        XCTAssertNil(name)
    }

    /// The same words in another case, or with a joiner after the last of them, are the same words.
    func testAPromptsOpeningInAnotherCaseOrWithAJoinerAfterItIsStillThePrompt() async throws {
        for thread in ["Read the ledger…", "READ THE LEDGER", "read the ledger\\u200c…", "read the ledger\\u200c"] {
            let name = try await rowName(thread: thread, prompt: "read the ledger and say what is left")
            XCTAssertNil(name, thread)
        }
    }

    func testANameInAnotherCaseThatIsNotThePromptIsShown() async throws {
        let name = try await rowName(thread: "Ledger audit", prompt: "read the ledger and say what is left")
        XCTAssertEqual(name, "Ledger audit")
    }

    /// At 81 characters `SessionTitle.clean` cuts inside Codex's own three dots.
    func testAMarkedCutOfAnyLengthIsStillThePrompt() async throws {
        let prompt = String(repeating: "ledger", count: 20)
        var shown: [Int] = []
        for length in 76...81 where try await rowName(thread: prompt.prefix(length - 3) + "...", prompt: prompt) != nil {
            shown.append(length)
        }
        XCTAssertEqual(shown, [])
    }

    func testAMarkOfAFullStopAndAnEllipsisIsStillThePrompt() async throws {
        let name = try await rowName(thread: "read the ledger.…", prompt: "read the ledger and say what is left")
        XCTAssertNil(name)
    }

    func testANameThatEndsInAFullStopAndIsNotThePromptIsShown() async throws {
        let name = try await rowName(thread: "Review the ledger.", prompt: "read the ledger and say what is left")
        XCTAssertEqual(name, "Review the ledger.")
    }

    func testANameThatOnlySharesItsFirstWordsWithThePromptIsShown() async throws {
        let prompt = "read the \\u200b ledger and say what is left"
        for (thread, prompt) in [
            ("read receipts", prompt),
            ("read the led ring", prompt),
            ("read the …", "read them all"),
        ] {
            let name = try await rowName(thread: thread, prompt: prompt)
            XCTAssertEqual(name, thread)
        }
    }

    /// Until the prompt has been read, nothing says that Codex's name is not the prompt's first words.
    /// History's title waits for nothing: it may be the prompt.
    func testACodexNameWaitsForThePromptToBeRead() async throws {
        let named = "rollout-2026-09-03T13-23-00-\(sessionID).jsonl"
        let opened = [
            CodexRollout.sessionMeta(sessionID: sessionID, cwd: cwd, at: at(900)),
            CodexRollout.turnContext(model: model, cwd: cwd, at: at(890)),
            CodexRollout.record(at: at(600), threadID: sessionID, responseID: "resp_a",
                                input: 1_000, cached: 400, output: 100, reasoning: 30),
        ]
        try tree.writeRollout(opened, named: named)
        try tree.writeIndex([
            CodexRollout.indexLine(id: sessionID, name: "Ledger review", updatedAt: "2026-09-03T10:23:19.280344Z"),
        ])
        let aggregator = await loaded()
        var names = await aggregator.chatNames()
        var found = await sessions(aggregator)
        XCTAssertEqual(names, [:], "no prompt was read")
        XCTAssertEqual(found.map(\.title), ["Ledger review"])

        try tree.writeRollout(opened + [
            CodexRollout.userMessage(at: at(500), text: "read the ledger", kinds: ["user.text"]),
        ], named: named)
        await aggregator.refresh()
        names = await aggregator.chatNames()
        found = await sessions(aggregator)
        XCTAssertEqual(names, [sessionID: ChatName(generated: "Ledger review")])
        XCTAssertEqual(found.map(\.title), ["Ledger review"])
    }
}
