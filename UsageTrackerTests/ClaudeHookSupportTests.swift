import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: which Claude Code is installed, read off the main actor and
/// kept. The copies are files of this test's; the one that runs is a shell script.
final class ClaudeHookSupportTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeHookSupportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func reader(
        known: String? = nil, bundled: String? = nil, login: String? = nil, printed: [String: String] = [:]
    ) -> ClaudeVersionReader {
        ClaudeVersionReader(
            inKnownPlaces: { known }, bundled: { bundled }, onLoginPATH: { login }, printed: { printed[$0] },
            home: "/Users/tester"
        )
    }

    /// What one copy of that version allows.
    private func allowance(_ version: String) -> ClaudeHookAllowance {
        ClaudeHookAllowance(copies: [.init(place: "in the Claude app", version: ClaudeVersion(version))])
    }

    /// Counts how often the login shell was asked for.
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }

    /// Answers one after the other, held back until `open()`.
    private actor Reads {
        private let answers: [ClaudeHookAllowance]
        private(set) var count = 0
        private var isOpen: Bool
        private var waiting: [CheckedContinuation<Void, Never>] = []

        init(_ answers: [ClaudeHookAllowance], isOpen: Bool) {
            self.answers = answers
            self.isOpen = isOpen
        }

        func next() async -> ClaudeHookAllowance {
            let answer = answers[min(count, answers.count - 1)]
            count += 1
            if !isOpen { await withCheckedContinuation { waiting.append($0) } }
            return answer
        }

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    // MARK: One copy's version

    func testThePathSaysTheVersionWhereAnInstallerPutItThere() throws {
        let versions = directory.appendingPathComponent("share/claude/versions", isDirectory: true)
        let bin = directory.appendingPathComponent("bin", isDirectory: true)
        for folder in [versions, bin] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data().write(to: versions.appendingPathComponent("2.1.357"))
        let link = bin.appendingPathComponent("claude")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: versions.appendingPathComponent("2.1.357"))

        let known = ClaudeVersion(major: 2, minor: 1, patch: 357)
        XCTAssertEqual(ClaudeVersionReader.version(inPath: link.path), known)
        for path in [
            "/Users/tester/Library/Application Support/Claude/claude-code/2.1.357/abc/claude.app/Contents/MacOS/claude",
            "/opt/homebrew/Caskroom/claude-code/2.1.357/claude",
        ] {
            XCTAssertEqual(ClaudeVersionReader.version(inPath: path), known, path)
        }
        for path in [
            "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js",
            "/Users/tester/.nodenv/versions/20.11.1/lib/node_modules/@anthropic-ai/claude-code/cli.js",
            "/usr/local/bin/claude",
        ] {
            XCTAssertNil(ClaudeVersionReader.version(inPath: path), path)
        }
    }

    func testACopyThatIsAskedPrintsItsVersionAndOneThatFailsSaysNothing() async throws {
        func stub(_ name: String, _ body: String) throws -> String {
            let file = directory.appendingPathComponent(name)
            try ("#!/bin/sh\n" + body + "\n").write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            return file.path
        }
        let environment = ["PATH": "/usr/bin:/bin"]
        let works = try stub("claude", #"[ "$*" = "--version" ] && echo "2.1.340 (Claude Code)""#)
        let printed = await ClaudeVersionReader.printedVersion(of: works, environment: environment)
        XCTAssertEqual(printed.flatMap { ClaudeVersion($0) }, ClaudeVersion(major: 2, minor: 1, patch: 340))

        let fails = try stub("broken", "echo 2.1.340; exit 3")
        let nothing = await ClaudeVersionReader.printedVersion(of: fails, environment: environment)
        XCTAssertNil(nothing)
        let absent = await ClaudeVersionReader.printedVersion(
            of: directory.appendingPathComponent("absent").path, environment: environment
        )
        XCTAssertNil(absent)
    }

    /// An npm `claude` needs the `node` beside it, and nobody is asked for a PATH to find it.
    func testACopyIsAskedWithItsOwnFolderFirstOnThePATH() {
        let environment = ClaudeVersionReader.environment(
            for: "/Users/tester/.nvm/versions/node/v24.1.0/bin/claude", base: ["PATH": "/usr/bin:/bin"],
            home: "/Users/tester", user: "tester"
        )
        XCTAssertEqual(
            environment["PATH"], "/Users/tester/.nvm/versions/node/v24.1.0/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        )
    }

    // MARK: The set for this Mac

    func testACopyIsAskedOnlyWhenItsPathDoesNotSay() async {
        let inPath = await reader(
            known: "/opt/homebrew/Caskroom/claude-code/2.1.100/claude",
            printed: ["/opt/homebrew/Caskroom/claude-code/2.1.100/claude": "2.1.357"]
        ).allowance()
        XCTAssertEqual(inPath.tier, .errors, "the path's word, not the other one")
        let asked = await reader(known: "/usr/local/bin/claude", printed: ["/usr/local/bin/claude": "2.1.357 (Claude Code)\n"]).allowance()
        XCTAssertEqual(asked.tier, .full)
    }

    /// Both copies read the one `settings.json`.
    func testTheOlderOfTwoCopiesDecidesAndNoAnswerIsTheBaseSet() async {
        let new = "/opt/homebrew/Caskroom/claude-code/2.1.357/claude"
        let old = "/Users/tester/Library/Application Support/Claude/claude-code/2.1.90/abc/claude.app/Contents/MacOS/claude"
        let cases: [(ClaudeVersionReader, ClaudeHookTier)] = [
            (reader(known: new, bundled: old), .errors), (reader(known: old, bundled: new), .errors),
            (reader(bundled: new), .full), (reader(known: new, bundled: "/usr/local/bin/claude"), .base),
            (reader(), .base),
        ]
        for (index, (reader, tier)) in cases.enumerated() {
            let allowed = await reader.allowance()
            XCTAssertEqual(allowed.tier, tier, "case \(index)")
        }
    }

    /// The words of the line under the hooks: the home folder is written "~".
    func testTheCopyThatDecidesIsNamedByItsPlace() async {
        let new = "/Users/tester/Library/Application Support/Claude/claude-code/2.1.357/abc/claude.app/Contents/MacOS/claude"
        let old = "/Users/tester/Library/Application Support/Claude/claude-code/2.1.90/abc/claude.app/Contents/MacOS/claude"
        let cli = "/Users/tester/.local/bin/claude"
        let app = await reader(known: cli, bundled: old, printed: [cli: "2.1.357"]).allowance()
        XCTAssertEqual(
            app.deciding, ClaudeHookAllowance.Copy(place: "in the Claude app", version: ClaudeVersion("2.1.90"))
        )
        let own = await reader(known: cli, bundled: new, printed: [cli: "2.1.90"]).allowance()
        XCTAssertEqual(
            own.deciding, ClaudeHookAllowance.Copy(place: "at ~/.local/bin/claude", version: ClaudeVersion("2.1.90"))
        )
    }

    /// Asking it starts the user's shell, so it is asked only where its copy could change the set.
    func testTheLoginShellIsAskedOnlyWhereItsCopyCouldChangeTheSet() async {
        func app(_ version: String) -> String {
            "/Users/tester/Library/Application Support/Claude/claude-code/\(version)/abc/claude.app/Contents/MacOS/claude"
        }
        let command = "/opt/homebrew/Caskroom/claude-code/2.1.357/claude"
        let cases: [(name: String, known: String?, bundled: String?, asked: Int)] = [
            ("no copy anywhere", nil, nil, 1),
            ("the app's copy knows everything", nil, app("2.1.357"), 1),
            ("the app's copy knows errors", nil, app("2.1.90"), 1),
            ("the app's copy knows the base set only", nil, app("2.1.77"), 0),
            ("the app's copy has no version to read", nil, "/Users/tester/claude.app/Contents/MacOS/claude", 0),
            ("a command in a known place", command, nil, 0),
            ("a command in a known place beside the app's copy", command, app("2.1.357"), 0),
            ("a command whose version nobody can read", "/usr/local/bin/claude", app("2.1.357"), 0),
        ]
        for (name, known, bundled, asked) in cases {
            let calls = Calls()
            var asking = reader(known: known, bundled: bundled)
            asking.onLoginPATH = { calls.add(); return nil }
            _ = await asking.allowance()
            XCTAssertEqual(calls.count, asked, name)
        }
    }

    /// A version manager's `claude` beside the Claude app: the oldest decides, wherever it was found.
    func testACopyOnlyTheLoginShellFindsCountsLikeAnyOther() async {
        let app = "/Users/tester/Library/Application Support/Claude/claude-code/2.1.357/abc/claude.app/Contents/MacOS/claude"
        let nvm = "/Users/tester/.nvm/versions/node/v24.1.0/bin/claude"

        let alone = await reader(login: nvm, printed: [nvm: "2.1.357 (Claude Code)\n"]).allowance()
        XCTAssertEqual(alone.tier, .full)

        let older = await reader(bundled: app, login: nvm, printed: [nvm: "2.1.90 (Claude Code)\n"]).allowance()
        XCTAssertEqual(older.tier, .errors)
        XCTAssertEqual(
            ClaudeHookOffer.text(installed: .errors, allowed: older),
            "Claude Code 2.1.90 at ~/.nvm/versions/node/v24.1.0/bin/claude is older and keeps interrupts off."
        )

        let newer = await reader(bundled: app, login: nvm, printed: [nvm: "2.1.360 (Claude Code)\n"]).allowance()
        XCTAssertEqual(newer.tier, .full)
    }

    // MARK: Kept for the launch

    @MainActor func testTheBaseSetStandsUntilTheAnswerAndTheAnswerUntilTheNext() async {
        let reads = Reads([allowance("2.1.357"), allowance("2.1.90")], isOpen: true)
        let support = ClaudeHookSupport(read: { await reads.next() })
        XCTAssertEqual(support.allowed, .unknown)
        XCTAssertEqual(support.allowed.tier, .base)
        await support.refresh()
        XCTAssertEqual(support.allowed.tier, .full)
        await support.refresh()
        XCTAssertEqual(support.allowed.tier, .errors, "Claude Code changed while Brioche ran")
    }

    @MainActor func testTwoCallsAtOnceReadOnce() async {
        let reads = Reads([allowance("2.1.357")], isOpen: false)
        let support = ClaudeHookSupport(read: { await reads.next() })
        let launch = Task { await support.refresh() }
        let settings = Task { await support.refresh() }
        // Both were queued on the main actor before this loop first leaves it.
        while await reads.count == 0 { await Task.yield() }
        await reads.open()
        await launch.value
        await settings.value
        let count = await reads.count
        XCTAssertEqual(count, 1)
        XCTAssertEqual(support.allowed.tier, .full)
    }
}
