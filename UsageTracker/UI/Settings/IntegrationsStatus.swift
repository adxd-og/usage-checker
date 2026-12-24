import Foundation

/// Where Settings › Integrations looks (spec 2026-12-23 UX pass § U3, O26).
struct IntegrationsPaths: Sendable {
    var claudeSettings: URL
    var claudeConfig: URL
    var codexConfig: URL
    var codexHooks: URL
    var helperLink: URL
    var binDirectory: URL
    /// What our own links point at.
    var cliTarget: URL

    static var live: IntegrationsPaths {
        IntegrationsPaths(
            claudeSettings: AgentPaths.claudeSettingsURL,
            claudeConfig: AgentPaths.claudeConfigURL,
            codexConfig: AgentPaths.codexConfigURL,
            codexHooks: AgentPaths.codexHooksURL,
            helperLink: AgentPaths.helperSymlinkURL,
            binDirectory: AgentPaths.binURL,
            cliTarget: AgentPaths.bundledCLIURL
        )
    }
}

/// The small files the hooks live in, re-read every `cadence` while the page or What's new is up.
struct IntegrationsHookStatus: Equatable, Sendable {
    static let cadence: Duration = .seconds(2)

    let claudeHooks: HookInstallStatus
    /// Which set of hooks that is; nil unless it is exactly one (`ClaudeHooksInstall`).
    let claudeTier: ClaudeHookTier?
    let codexNotify: HookInstallStatus
    let codexHooks: HookInstallStatus
    let codexTrust: AgentHooksInstaller.CodexTrustStatus

    static func read(paths: IntegrationsPaths) -> IntegrationsHookStatus {
        let helper = paths.helperLink.path
        let claude = AgentHooksInstaller.claudeInstall(settingsURL: paths.claudeSettings, helperPath: helper)
        return IntegrationsHookStatus(
            claudeHooks: claude.status,
            claudeTier: claude.tier,
            codexNotify: AgentHooksInstaller.codexStatus(configURL: paths.codexConfig, helperPath: helper),
            codexHooks: AgentHooksInstaller.codexHooksStatus(hooksURL: paths.codexHooks, helperPath: helper),
            codexTrust: AgentHooksInstaller.codexTrust(configURL: paths.codexConfig, hooksURL: paths.codexHooks)
        )
    }
}

/// Everything the page shows that comes from disk, taken in one read. `~/.claude.json` can run to
/// megabytes: read when the page shows and after an action, never in the loop and never on the
/// main thread.
struct IntegrationsStatus: Equatable, Sendable {
    var hooks: IntegrationsHookStatus
    let statusLine: HookInstallStatus
    let claudeMCP: HookInstallStatus
    let codexMCP: HookInstallStatus
    /// The link an installer writes (`AgentPaths.usableCLILink`).
    let cliPath: String
    let cliExists: Bool
    let briocheIsForeign: Bool
    let omeletteIsForeign: Bool
    /// The config files that are there to be opened.
    let existingFiles: Set<URL>

    var bothCLINamesForeign: Bool { briocheIsForeign && omeletteIsForeign }

    static func read(paths: IntegrationsPaths) -> IntegrationsStatus {
        let files = FileManager.default
        let cliPath = AgentPaths.usableCLILink(binDirectory: paths.binDirectory, target: paths.cliTarget).path
        func isForeign(_ name: String) -> Bool {
            AgentPaths.cliLinkIsForeign(paths.binDirectory.appendingPathComponent(name), target: paths.cliTarget)
        }
        return IntegrationsStatus(
            hooks: IntegrationsHookStatus.read(paths: paths),
            statusLine: StatusLineInstaller.status(settingsURL: paths.claudeSettings, cliPath: cliPath),
            claudeMCP: MCPInstaller.claudeStatus(configURL: paths.claudeConfig, cliPath: cliPath),
            codexMCP: MCPInstaller.codexStatus(configURL: paths.codexConfig, cliPath: cliPath),
            cliPath: cliPath,
            cliExists: files.fileExists(atPath: cliPath),
            briocheIsForeign: isForeign(AgentPaths.cliName),
            omeletteIsForeign: isForeign(AgentPaths.legacyCLIName),
            existingFiles: Set(
                [paths.claudeSettings, paths.claudeConfig, paths.codexConfig, paths.codexHooks]
                    .filter { files.fileExists(atPath: $0.path) }
            )
        )
    }
}
