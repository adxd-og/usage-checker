import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F4: "Never the first prompt: that is the user's text, and a Codex
/// `thread_name` that is the opening of the first prompt is no name." These are the inputs the other
/// tests leave out: something that draws nothing before the first word or inside a word, an accented
/// letter at the eightieth place, where the prompt's opening is cut, and a cut between two marks of
/// one letter.
final class CodexSessionNamesVerification3Tests: XCTestCase {
    private var directory: URL!
    private var tree: CodexTree!
    private let chat = "01a066cb-03db-7df0-b2da-077f9731adfd"
    private let cwd = "/tmp/Codex Fixtures/alpha app"
    private let written = "2026-09-03T10:23:19.280344Z"
    /// Taken when a test first asks, not when XCTest builds every test case at the start of the run.
    private lazy var now = Date()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexSessionNamesVerification3Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        tree = try CodexTree(under: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The name a live row gets for a chat whose log holds `prompt` and which the index calls
    /// `thread`, both written with JSON's own escapes.
    private func rowName(thread: String, prompt: String) async throws -> String? {
        let asked = now.addingTimeInterval(-600)
        let line = CodexRollout.userMessage(at: asked, text: "PROMPT", kinds: ["user.text"])
        try tree.writeRollout([
            CodexRollout.sessionMeta(sessionID: chat, cwd: cwd, at: asked),
            line.replacingOccurrences(of: "PROMPT", with: prompt),
        ], named: "rollout-2026-09-03T13-23-00-\(chat).jsonl")
        try tree.writeIndex([CodexRollout.indexLine(id: chat, name: thread, updatedAt: written)])
        let codex = tree.aggregator()
        await codex.refresh()
        return await codex.chatNames()[chat]?.generated
    }

    /// A variation selector or a grapheme joiner left alone in front of a pasted prompt is a word
    /// of its own, and nobody sees it or the space after it.
    func testSomethingThatDrawsNothingBeforeTheFirstWordOfEitherTextIsNoWayToAName() async throws {
        var shown: [String] = []
        for (what, thread, prompt) in [
            ("a variation selector and a space, in the prompt",
             "read the ledger\\u2026", "\\ufe0f read the ledger and say what is left"),
            ("a grapheme joiner and a line break, in the prompt",
             "read the ledger\\u2026", "\\u034f\\nread the ledger and say what is left"),
            ("a variation selector and a space, in the name",
             "\\ufe0f read the ledger\\u2026", "read the ledger and say what is left"),
        ] {
            if let name = try await rowName(thread: thread, prompt: prompt) { shown.append("\(what): \(name)") }
        }
        XCTAssertEqual(shown, [], "the name is the opening of the first prompt")
    }

    /// Not only the joiners: whatever draws nothing is left out of both texts, inside a word and
    /// after the cut's mark as well.
    func testSomethingThatDrawsNothingInsideAWordOrAfterTheMarkDoesNotHideThePrompt() async throws {
        var shown: [String] = []
        for (what, thread, prompt) in [
            ("a grapheme joiner inside a word of the prompt",
             "read the ledger\\u2026", "read the led\\u034fger and say what is left"),
            ("a variation selector inside a word of the name",
             "read the led\\ufe0fger\\u2026", "read the ledger and say what is left"),
            ("a variation selector after the mark",
             "read the ledger\\u2026\\ufe0f", "read the ledger and say what is left"),
        ] {
            if let name = try await rowName(thread: thread, prompt: prompt) { shown.append("\(what): \(name)") }
        }
        XCTAssertEqual(shown, [], "the name is the opening of the first prompt")
    }

    /// The prompt's opening is cut at eighty characters and read afterwards: an accent on the
    /// eightieth, written as a scalar of its own, stays with its letter.
    func testAnAccentOnTheEightiethCharacterIsStillReadWithItsLetter() async throws {
        let start = String(repeating: "a", count: 79)
        for (what, last, typed) in [
            ("one scalar in the name, two in the prompt", "\\u00e9", "e\\u0301"),
            ("two scalars in the name, one in the prompt", "e\\u0301", "\\u00e9"),
        ] {
            let name = try await rowName(thread: start + last, prompt: start + typed + " and the rest of it")
            XCTAssertNil(name, what)
        }
    }

    /// A letter can carry two marks, and Codex can cut between them. The marks are written as the
    /// keyboard sends them, and the one typed second can sort before the first when the letter is
    /// decomposed: the name is still the start of what was typed. Ruled: a name that opens the
    /// prompt as the two are written, or as they are read, is no name.
    func testACutBetweenTheTwoMarksOfALetterIsStillThePrompt() async throws {
        var shown: [String] = []
        for (what, thread, prompt) in [
            ("a comma above right and then a grave", "x\\u0315\\u2026", "x\\u0315\\u0300y z"),
            ("Vietnamese, a circumflexed e and then the dot below",
             "Ti\\u1ebfng Vi\\u00ea\\u2026", "Ti\\u1ebfng Vi\\u00ea\\u0323t c\\u1ee7a t\\u00f4i"),
            ("an acute and then a dot below, marked with three dots", "fix e\\u0301...", "fix e\\u0301\\u0323 now"),
            ("Arabic, shadda and then fatha",
             "\\u0627\\u0644\\u0633\\u0651\\u2026", "\\u0627\\u0644\\u0633\\u0651\\u064e\\u0644\\u0627\\u0645"),
            ("Hebrew, dagesh and then patah", "\\u05d1\\u05bc\\u2026", "\\u05d1\\u05bc\\u05b7\\u05d9\\u05ea"),
        ] {
            if let name = try await rowName(thread: thread, prompt: prompt) { shown.append("\(what): \(name)") }
        }
        XCTAssertEqual(shown, [], "the name is the opening of the first prompt")
    }
}
