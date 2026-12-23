import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4: "Never the first prompt: that is the user's text, and a Codex
/// `thread_name` that is the opening of the first prompt is no name." The builder's test covers a
/// short prompt and the two cut marks; these are the other ways the two texts can meet.
final class CodexSessionNamesVerificationTests: XCTestCase {
    private var directory: URL!
    private var tree: CodexTree!
    private let chat = "01a066cb-03db-7df0-b2da-077f9731adfd"
    private let oldChat = "01a066cb-9999-7df0-b2da-077f9731adfd"
    private let cwd = "/tmp/Codex Fixtures/alpha app"
    private let written = "2026-09-03T10:23:19.280344Z"
    /// Taken when a test first asks, not when XCTest builds every test case at the start of the run.
    private lazy var now = Date()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexSessionNamesVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        tree = try CodexTree(under: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A rollout whose chat was opened ten minutes ago with `prompt`, and whose first turn has not
    /// billed anything yet.
    private func writeOpening(prompt: String) throws {
        let asked = now.addingTimeInterval(-600)
        try tree.writeRollout([
            CodexRollout.sessionMeta(sessionID: chat, cwd: cwd, at: asked),
            CodexRollout.turnContext(model: "gpt-5.6-terra", cwd: cwd, at: asked),
            CodexRollout.userMessage(at: asked, text: prompt, kinds: ["user.text"]),
        ], named: "rollout-2026-09-03T13-23-00-\(chat).jsonl")
    }

    private func names(thread name: String) async throws -> [String: ChatName] {
        try tree.writeIndex([CodexRollout.indexLine(id: chat, name: name, updatedAt: written)])
        let codex = tree.aggregator()
        await codex.refresh()
        return await codex.chatNames()
    }

    /// A long prompt is cut by one rule for the chat's title and by another for the name: Codex's
    /// whole first message must still be refused.
    func testAThreadNamedByTheWholeOfALongPromptHasNoName() async throws {
        let prompt = String(repeating: "read the ledger and say what is left ", count: 8)
        try writeOpening(prompt: prompt)
        let found = try await names(thread: prompt.trimmingCharacters(in: .whitespaces))
        XCTAssertEqual(found, [:])
    }

    /// Pasted text can carry a zero-width space of its own. It is dropped from the name before the
    /// whitespace is made one space, and from the prompt after it.
    func testAPromptWithAnInvisibleCharacterStillRefusesTheNameMadeOfIt() async throws {
        let prompt = "read the \u{200B} ledger and say what is left"
        try writeOpening(prompt: prompt)
        let found = try await names(thread: "read the \u{200B} ledger")
        XCTAssertEqual(found, [:], "the name is the opening of the first prompt")
    }

    /// A chat that ages past 92 days prunes the first prompts of every chat that has no billed turn
    /// yet, the one being typed into included: its prompt is gone, and its name is still the prompt.
    func testAThreadWithNoBilledTurnKeepsBeingRefusedWhenAnOldChatAgesOut() async throws {
        try writeOpening(prompt: "read the ledger and say what is left")
        let alone = try await names(thread: "read the ledger and…")
        XCTAssertEqual(alone, [:], "refused while nothing ages out")

        let longAgo = now.addingTimeInterval(-100 * 86_400)
        try tree.writeRollout([
            CodexRollout.sessionMeta(sessionID: oldChat, cwd: cwd, at: longAgo),
            CodexRollout.turnContext(model: "gpt-5.6-terra", cwd: cwd, at: longAgo),
            CodexRollout.userMessage(at: longAgo, text: "an old question", kinds: ["user.text"]),
            CodexRollout.record(at: longAgo, threadID: oldChat, responseID: "resp_old",
                                input: 1_000, cached: 400, output: 100, reasoning: 30),
        ], day: "2026/05/29", named: "rollout-2026-05-29T13-23-00-\(oldChat).jsonl")
        let found = try await names(thread: "read the ledger and…")
        XCTAssertEqual(found, [:], "the name is the opening of the first prompt")
    }
}
