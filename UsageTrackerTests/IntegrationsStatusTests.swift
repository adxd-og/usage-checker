import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O26: `~/.claude.json` can run to megabytes, and the page read it
/// and checked both links while it drew. One read takes everything the page shows.
final class IntegrationsStatusTests: XCTestCase {
    private var home: URL!
    private var paths: IntegrationsPaths!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("IntegrationsStatusTests-\(UUID().uuidString)")
        // The folder's name is how the installers know an entry of ours (`ourCommandMarker`).
        for folder in ["UsageTracker/bin", ".claude", ".codex"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        paths = IntegrationsPaths(
            claudeSettings: home.appendingPathComponent(".claude/settings.json"),
            claudeConfig: home.appendingPathComponent(".claude.json"),
            codexConfig: home.appendingPathComponent(".codex/config.toml"),
            codexHooks: home.appendingPathComponent(".codex/hooks.json"),
            helperLink: home.appendingPathComponent("UsageTracker/bin/omelette-hook"),
            binDirectory: home.appendingPathComponent("UsageTracker/bin"),
            cliTarget: home.appendingPathComponent("Brioche.app/Contents/Helpers/omelette")
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private var briocheLink: String { home.appendingPathComponent("UsageTracker/bin/brioche").path }
    private var omeletteLink: String { home.appendingPathComponent("UsageTracker/bin/omelette").path }

    func testAMacWithNoneOfTheFiles() {
        let status = IntegrationsStatus.read(paths: paths)
        for one in [status.hooks.claudeHooks, status.hooks.codexHooks, status.hooks.codexNotify, status.statusLine, status.claudeMCP, status.codexMCP] {
            XCTAssertEqual(one, .notInstalled)
        }
        XCTAssertEqual(status.cliPath, briocheLink)
        XCTAssertFalse(status.cliExists)
        XCTAssertFalse(status.briocheIsForeign)
        XCTAssertTrue(status.existingFiles.isEmpty)
    }

    func testOneReadTakesEveryRowAndWhichFilesAreThere() throws {
        try MCPInstaller.installClaude(configURL: paths.claudeConfig, cliPath: briocheLink)
        try AgentHooksInstaller.installClaude(settingsURL: paths.claudeSettings, helperPath: paths.helperLink.path)
        let status = IntegrationsStatus.read(paths: paths)
        XCTAssertEqual(status.claudeMCP, .installed)
        XCTAssertEqual(status.hooks.claudeHooks, .installed)
        XCTAssertEqual(status.statusLine, .notInstalled)
        XCTAssertEqual(status.existingFiles, [paths.claudeConfig, paths.claudeSettings])
    }

    func testAnotherToolsBriocheSendsTheInstallersToTheOldName() throws {
        try Data("theirs".utf8).write(to: URL(fileURLWithPath: briocheLink))
        var status = IntegrationsStatus.read(paths: paths)
        XCTAssertTrue(status.briocheIsForeign)
        XCTAssertFalse(status.omeletteIsForeign)
        XCTAssertFalse(status.bothCLINamesForeign)
        XCTAssertEqual(status.cliPath, omeletteLink)

        try Data("theirs".utf8).write(to: URL(fileURLWithPath: omeletteLink))
        status = IntegrationsStatus.read(paths: paths)
        XCTAssertTrue(status.bothCLINamesForeign)
        XCTAssertTrue(status.cliExists)
    }

    /// A file that does not parse is a conflict on its own row and hides nothing else.
    func testABrokenClaudeConfigIsOneRowsConflict() throws {
        try Data("{ not json".utf8).write(to: paths.claudeConfig)
        try AgentHooksInstaller.installClaude(settingsURL: paths.claudeSettings, helperPath: paths.helperLink.path)
        let status = IntegrationsStatus.read(paths: paths)
        XCTAssertTrue(IntegrationsSettingsCopy.isConflict(status.claudeMCP))
        XCTAssertEqual(status.hooks.claudeHooks, .installed)
    }

    /// What the two-second loop re-reads: the small files, never `~/.claude.json`.
    func testTheHookReadSeesAChangeOnItsOwn() throws {
        XCTAssertEqual(IntegrationsHookStatus.read(paths: paths).claudeHooks, .notInstalled)
        try AgentHooksInstaller.installClaude(settingsURL: paths.claudeSettings, helperPath: paths.helperLink.path)
        XCTAssertEqual(IntegrationsHookStatus.read(paths: paths).claudeHooks, .installed)
    }

    /// Spec 2026-12-23 features 4.5 § F5: the page says what an update would add.
    func testTheHookReadSaysWhichSetIsInstalled() throws {
        XCTAssertNil(IntegrationsHookStatus.read(paths: paths).claudeTier)
        for tier in ClaudeHookTier.allCases {
            try AgentHooksInstaller.installClaude(
                settingsURL: paths.claudeSettings, helperPath: paths.helperLink.path, tier: tier
            )
            let status = IntegrationsHookStatus.read(paths: paths)
            XCTAssertEqual(status.claudeHooks, .installed)
            XCTAssertEqual(status.claudeTier, tier)
        }
    }
}
