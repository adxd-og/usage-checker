import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O26: one read takes everything Settings › Integrations shows, so
/// each row has to come from its own installer's file. The builder's cases install Claude's two;
/// these install all six.
final class IntegrationsStatusAllRowsVerificationTests: XCTestCase {
    private var home: URL!
    private var paths: IntegrationsPaths!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("IntegrationsStatusAllRowsVerificationTests-\(UUID().uuidString)")
        // The folder's name is how the installers know an entry of ours (`ourCommandMarker`).
        for folder in ["UsageTracker/bin", ".claude", ".codex"] {
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent(folder), withIntermediateDirectories: true
            )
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

    func testEveryRowIsReadFromItsOwnFileAndEveryFileThereCanBeOpened() throws {
        let helper = paths.helperLink.path
        let cli = paths.binDirectory.appendingPathComponent("brioche").path
        try AgentHooksInstaller.installClaude(settingsURL: paths.claudeSettings, helperPath: helper)
        try StatusLineInstaller.install(settingsURL: paths.claudeSettings, cliPath: cli)
        try MCPInstaller.installClaude(configURL: paths.claudeConfig, cliPath: cli)
        try AgentHooksInstaller.installCodexHooks(hooksURL: paths.codexHooks, helperPath: helper)
        try AgentHooksInstaller.installCodex(configURL: paths.codexConfig, helperPath: helper)
        try MCPInstaller.installCodex(configURL: paths.codexConfig, cliPath: cli)

        let status = IntegrationsStatus.read(paths: paths)

        XCTAssertEqual(status.hooks.claudeHooks, .installed, "Claude hooks")
        XCTAssertEqual(status.statusLine, .installed, "status line")
        XCTAssertEqual(status.claudeMCP, .installed, "Claude MCP")
        XCTAssertEqual(status.hooks.codexHooks, .installed, "Codex hooks")
        XCTAssertEqual(status.hooks.codexNotify, .installed, "Codex notify")
        XCTAssertEqual(status.codexMCP, .installed, "Codex MCP")
        XCTAssertEqual(
            status.existingFiles,
            [paths.claudeSettings, paths.claudeConfig, paths.codexConfig, paths.codexHooks]
        )
    }

    /// Each CLI's server entry is its own: registered in one, the other's row does not say so.
    func testAnMCPEntryInOneCLIDoesNotReadAsInstalledInTheOther() throws {
        let cli = paths.binDirectory.appendingPathComponent("brioche").path
        try MCPInstaller.installCodex(configURL: paths.codexConfig, cliPath: cli)

        let codexOnly = IntegrationsStatus.read(paths: paths)

        XCTAssertEqual(codexOnly.codexMCP, .installed)
        XCTAssertEqual(codexOnly.claudeMCP, .notInstalled)

        try FileManager.default.removeItem(at: paths.codexConfig)
        try MCPInstaller.installClaude(configURL: paths.claudeConfig, cliPath: cli)

        let claudeOnly = IntegrationsStatus.read(paths: paths)

        XCTAssertEqual(claudeOnly.claudeMCP, .installed)
        XCTAssertEqual(claudeOnly.codexMCP, .notInstalled)
    }
}
