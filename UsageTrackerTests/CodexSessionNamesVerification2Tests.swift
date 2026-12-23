import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4: "Never the first prompt: that is the user's text, and a Codex
/// `thread_name` that is the opening of the first prompt is no name." The boundaries of that
/// comparison after its fix round: every length a name can be cut at, blanks before and between the
/// words, which of two rollouts holds the first prompt, and the same words written two ways.
final class CodexSessionNamesVerification2Tests: XCTestCase {
    private var directory: URL!
    private var tree: CodexTree!
    private let chat = "01a066cb-03db-7df0-b2da-077f9731adfd"
    private let otherChat = "01a066cb-1111-7df0-b2da-077f9731adfd"
    private let laterThread = "01a066cb-2222-7df0-b2da-077f9731adfd"
    private let cwd = "/tmp/Codex Fixtures/alpha app"
    private let written = "2026-09-03T10:23:19.280344Z"
    /// Taken when a test first asks, not when XCTest builds every test case at the start of the run.
    private lazy var now = Date()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexSessionNamesVerification2Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        tree = try CodexTree(under: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// One rollout of `session`, in the file of `thread`, whose user typed `prompt` `ago` seconds
    /// ago. `prompt` is written with JSON's own escapes.
    private func writeRollout(session: String, thread: String, prompt: String, ago: TimeInterval) throws {
        let asked = now.addingTimeInterval(-ago)
        let line = CodexRollout.userMessage(at: asked, text: "PROMPT", kinds: ["user.text"])
        try tree.writeRollout([
            CodexRollout.sessionMeta(sessionID: session, threadID: thread, cwd: cwd, at: asked),
            line.replacingOccurrences(of: "PROMPT", with: prompt),
        ], named: "rollout-2026-09-03T13-23-00-\(thread).jsonl")
    }

    private func liveNames(index: [(id: String, name: String)]) async throws -> [String: String] {
        try tree.writeIndex(index.map { CodexRollout.indexLine(id: $0.id, name: $0.name, updatedAt: written) })
        let codex = tree.aggregator()
        await codex.refresh()
        return await codex.chatNames().compactMapValues(\.generated)
    }

    /// Codex names a thread by the first words of its prompt, whole or cut and marked, and the name
    /// is cut a second time at eighty characters. At no length, for a prompt that just fits, just
    /// does not and is far longer, may what comes out of that be shown.
    func testAnOpeningOfAnyLengthIsNoNameMarkedOrNot() throws {
        let words = String(repeating: "read the ledger and say what is left of it ", count: 6)
        for length in [80, 81, 200] {
            let prompt = String(words.prefix(length - 1)) + "z"
            XCTAssertEqual(prompt.count, length)
            let opening = CodexUsageAggregator.promptOpening(prompt)
            var shown: [String] = []
            for cut in Array(1...80) + [length] {
                for mark in ["", "…", "..."] {
                    let thread = String(prompt.prefix(cut)) + mark
                    let name = try XCTUnwrap(SessionTitle.clean(thread))
                    if !CodexUsageAggregator.opensThePrompt(name, prompt: opening) { shown.append(name) }
                }
            }
            XCTAssertEqual(shown, [], "a prompt of \(length) characters")
        }
    }

    /// More blanks and invisible characters than a name is long stand before the first word.
    func testBlanksBeforeTheFirstWordDoNotPushThePromptOutOfTheComparison() async throws {
        let blanks = String(repeating: "\\u3164\\u2800\\u200b\\u3000\\ufffc ", count: 30)
        try writeRollout(session: chat, thread: chat, prompt: blanks + "read the ledger and say", ago: 600)
        let found = try await liveNames(index: [(chat, "read the ledger…")])
        XCTAssertEqual(found, [:])
    }

    func testWhitespaceOfAnyWidthBetweenTheWordsIsNoWayToAName() async throws {
        var shown: [String] = []
        for gap in ["\\r\\n", "\\t", "\\u00a0", "\\u3000", "\\u2003", " \\r\\n\\t "] {
            let prompt = "read\(gap)the ledger\(gap)and say what is left"
            try writeRollout(session: chat, thread: chat, prompt: prompt, ago: 600)
            for thread in ["read the ledger…", "read\(gap)the ledger\(gap)...", prompt] {
                if let name = try await liveNames(index: [(chat, thread)])[chat] {
                    shown.append("\(gap): \(name)")
                }
            }
        }
        XCTAssertEqual(shown, [])
    }

    /// A name that goes on past the prompt is not the prompt's opening.
    func testANameThatOnlyStartsWithTheWholePromptIsShown() async throws {
        try writeRollout(session: chat, thread: chat, prompt: "fix it", ago: 600)
        for (thread, expected) in [
            ("fix it quickly, the login", "fix it quickly, the login"),
            ("fix items…", "fix items…"),
            ("fix it…", nil),
            ("fix it", nil),
        ] as [(String, String?)] {
            let found = try await liveNames(index: [(chat, thread)])
            XCTAssertEqual(found[chat], expected, thread)
        }
    }

    /// A chat that spans two rollouts is compared with the prompt typed first, whichever of the two
    /// files is read first.
    func testTheEarlierOfTwoRolloutsIsTheOneThatOpensTheChat() async throws {
        // `chat`: its own file holds the earlier prompt. `otherChat`: the second file does.
        try writeRollout(session: chat, thread: chat, prompt: "read the ledger", ago: 900)
        try writeRollout(session: chat, thread: laterThread, prompt: "now fix the login", ago: 300)
        let second = "01a066cb-3333-7df0-b2da-077f9731adfd"
        try writeRollout(session: otherChat, thread: otherChat, prompt: "now fix the login", ago: 300)
        try writeRollout(session: otherChat, thread: second, prompt: "read the ledger", ago: 900)

        let opening = try await liveNames(index: [(chat, "read the ledger…"), (otherChat, "read the ledger…")])
        XCTAssertEqual(opening, [:])
        let later = try await liveNames(index: [(chat, "now fix the login"), (otherChat, "now fix the login")])
        XCTAssertEqual(later, [chat: "now fix the login", otherChat: "now fix the login"])
    }

    /// "é" is one scalar or an "e" and a combining accent: the same letter, and equal to Swift. A
    /// name written one way is still the opening of a prompt written the other.
    func testTheSameWordsWrittenComposedAndDecomposedAreStillThePrompt() async throws {
        var shown: [String] = []
        for (prompt, thread) in [
            ("fix the cafe\\u0301 menu today", "fix the caf\\u00e9…"),
            ("fix the caf\\u00e9 menu today", "fix the cafe\\u0301…"),
            ("\\u0438\\u0306 the ledger is off", "\\u0439 the ledger\\u2026"),
        ] {
            try writeRollout(session: chat, thread: chat, prompt: prompt, ago: 600)
            if let name = try await liveNames(index: [(chat, thread)])[chat] { shown.append(name) }
        }
        XCTAssertEqual(shown, [], "the name is the opening of the first prompt")
    }
}
