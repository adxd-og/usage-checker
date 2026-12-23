import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5, re-test of the fix round: which copies of Claude Code are
/// read (the login shell's only where it could change the set), what the line under the hooks then
/// says, and which of the entries we write Claude Code waits for. No shell and no `claude` runs:
/// every copy is a path and a printed line handed to the reader.
final class ClaudeHookTierVerification2Tests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeHookTierVerification2Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }

    /// One Mac: a version per copy that is there; "?" for a copy nobody can read the version of.
    private struct Mac {
        let name: String
        var app: String? = nil
        var command: String? = nil
        var shell: String? = nil
        /// How often the login shell is asked in one read.
        let asked: Int
        let tier: ClaudeHookTier
        /// The line with the base, the errors and the full set installed.
        let lines: [String?]
    }

    private static let commandPath = "/Users/tester/.local/bin/claude"
    private static let shellPath = "/Users/tester/.nvm/versions/node/v24.1.0/bin/claude"
    private static let atCommand = "at ~/.local/bin/claude"
    private static let atShell = "at ~/.nvm/versions/node/v24.1.0/bin/claude"
    private static let inApp = "in the Claude app"

    private func unknown(_ copy: String) -> String {
        "Claude Code \(copy) does not know all of these hooks. Update writes the ones it knows."
    }

    private func older(_ copy: String, keeps what: String) -> String {
        "Claude Code \(copy) is older and keeps \(what) off."
    }

    private func read(_ mac: Mac) async -> (allowed: ClaudeHookAllowance, asked: Int) {
        var printed: [String: String] = [:]
        var app: String?
        if let version = mac.app {
            app = version == "?"
                ? "/Users/tester/claude.app/Contents/MacOS/claude"
                : "/Users/tester/Library/Application Support/Claude/claude-code/\(version)/abc/claude.app/Contents/MacOS/claude"
        }
        var command: String?
        if let version = mac.command {
            command = Self.commandPath
            if version != "?" { printed[Self.commandPath] = "\(version) (Claude Code)\n" }
        }
        var shell: String?
        if let version = mac.shell {
            shell = Self.shellPath
            if version != "?" { printed[Self.shellPath] = "\(version) (Claude Code)\n" }
        }
        let calls = Calls()
        let reader = ClaudeVersionReader(
            inKnownPlaces: { [command] in command },
            bundled: { [app] in app },
            onLoginPATH: { [shell] in calls.add(); return shell },
            printed: { [printed] in printed[$0] },
            home: "/Users/tester"
        )
        let allowed = await reader.allowance()
        return (allowed, calls.count)
    }

    private func check(_ macs: [Mac], file: StaticString = #filePath, line: UInt = #line) async {
        for mac in macs {
            let (allowed, asked) = await read(mac)
            XCTAssertEqual(asked, mac.asked, "asked: \(mac.name)", file: file, line: line)
            XCTAssertEqual(allowed.tier, mac.tier, "set: \(mac.name)", file: file, line: line)
            let said = ClaudeHookTier.allCases.map { ClaudeHookOffer.text(installed: $0, allowed: allowed) }
            XCTAssertEqual(said, mac.lines, "lines: \(mac.name)", file: file, line: line)
        }
    }

    /// No command in a usual folder. The shell is asked once, or not at all.
    func testTheShellsCopyCountsOnlyWhereItCouldChangeTheSet() async {
        let everything = ["Update to show errors and interrupts", "Update to show interrupts", nil]
        await check([
            Mac(name: "no copy anywhere", asked: 1, tier: .base, lines: [nil, nil, nil]),
            Mac(name: "the shell's copy alone", shell: "2.1.90", asked: 1, tier: .errors,
                lines: ["Update to show errors", nil, unknown("2.1.90")]),
            Mac(name: "the shell's copy alone, unreadable", shell: "?", asked: 1, tier: .base, lines: [nil, nil, nil]),
            Mac(name: "app base, newer on the shell", app: "2.1.77", shell: "2.1.357", asked: 0, tier: .base,
                lines: [nil, unknown("2.1.77"), unknown("2.1.77")]),
            Mac(name: "app unreadable, newer on the shell", app: "?", shell: "2.1.357", asked: 0, tier: .base,
                lines: [nil, nil, nil]),
            Mac(name: "app errors, nothing on the shell", app: "2.1.90", asked: 1, tier: .errors,
                lines: ["Update to show errors", nil, unknown("2.1.90")]),
            Mac(name: "app errors, older on the shell", app: "2.1.90", shell: "2.1.50", asked: 1, tier: .base,
                lines: [
                    older("2.1.50 \(Self.atShell)", keeps: "errors"),
                    unknown("2.1.50 \(Self.atShell)"), unknown("2.1.50 \(Self.atShell)"),
                ]),
            Mac(name: "app errors, newer on the shell", app: "2.1.90", shell: "2.1.357", asked: 1, tier: .errors,
                lines: [
                    "Update to show errors", older("2.1.90 \(Self.inApp)", keeps: "interrupts"),
                    unknown("2.1.90 \(Self.inApp)"),
                ]),
            Mac(name: "app errors, unreadable on the shell", app: "2.1.90", shell: "?", asked: 1, tier: .base,
                lines: [nil, nil, nil]),
            Mac(name: "app full, nothing on the shell", app: "2.1.357", asked: 1, tier: .full, lines: everything),
            Mac(name: "app full, newer on the shell", app: "2.1.357", shell: "2.1.360", asked: 1, tier: .full,
                lines: everything),
            Mac(name: "app full, the same on the shell", app: "2.1.357", shell: "2.1.357", asked: 1, tier: .full,
                lines: everything),
            Mac(name: "app full, unreadable on the shell", app: "2.1.357", shell: "?", asked: 1, tier: .base,
                lines: [nil, nil, nil]),
        ])
    }

    /// A command in a usual folder: the shell is never asked, and that command is read and named
    /// also where the app's copy allows no more than the base set already.
    func testACommandInAUsualFolderIsReadWhateverTheAppsCopyAllows() async {
        await check([
            Mac(name: "app base, older command", app: "2.1.70", command: "2.0.5", shell: "2.1.357", asked: 0,
                tier: .base, lines: [nil, unknown("2.0.5 \(Self.atCommand)"), unknown("2.0.5 \(Self.atCommand)")]),
            Mac(name: "app unreadable, readable command", app: "?", command: "2.1.50", asked: 0, tier: .base,
                lines: [nil, unknown("2.1.50 \(Self.atCommand)"), unknown("2.1.50 \(Self.atCommand)")]),
            Mac(name: "app base, unreadable command", app: "2.1.50", command: "?", asked: 0, tier: .base,
                lines: [nil, unknown("2.1.50 \(Self.inApp)"), unknown("2.1.50 \(Self.inApp)")]),
            Mac(name: "app full, older command", app: "2.1.357", command: "2.1.90", asked: 0, tier: .errors,
                lines: [
                    "Update to show errors", older("2.1.90 \(Self.atCommand)", keeps: "interrupts"),
                    unknown("2.1.90 \(Self.atCommand)"),
                ]),
        ])
    }

    /// Settings and the tour say Claude Code waits for the permission hook and, where there is one,
    /// for the interrupt's, and for no other. Read from the file each set's install writes.
    func testClaudeCodeWaitsForThePermissionAndInterruptEntriesAlone() throws {
        for tier in ClaudeHookTier.allCases {
            let settings = directory.appendingPathComponent("settings-\(tier.rawValue).json")
            try AgentHooksInstaller.installClaude(
                settingsURL: settings, helperPath: "/Users/tester/omelette-hook", tier: tier
            )
            let hooks = try XCTUnwrap(try SettingsFile.readJSON(settings)["hooks"] as? [String: Any])
            var waited: [String] = []
            for (event, value) in hooks {
                for group in try XCTUnwrap(value as? [[String: Any]]) {
                    for entry in try XCTUnwrap(group["hooks"] as? [[String: Any]])
                    where entry["async"] as? Bool != true {
                        waited.append("\(event) \(group["matcher"] as? String ?? "")")
                    }
                }
            }
            XCTAssertEqual(
                waited.sorted(), tier == .full ? ["Interrupt ", "PermissionRequest "] : ["PermissionRequest "],
                "\(tier)"
            )
        }
    }
}
