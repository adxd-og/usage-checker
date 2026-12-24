import SwiftUI

/// Settings › Integrations' words and rules (`Settings-Integrations(-Light).dc.html`).
/// The 2.x text rules stay the source of the status words, the buttons and the long
/// captions; the mockup's one-line captions are new here, and the long ones are hover
/// help.
enum IntegrationsSettingsCopy {
    static let claudeHeader = "Claude Code"
    static let codexHeader = "Codex"
    static let hooksTitle = "Hooks"
    static let statusLineTitle = "Status line"
    static let mcpTitle = "MCP server"
    static let codexNotifyTitle = "Notify for finished turns"

    static let claudeHooksCaption = "Each event is read on this Mac and Brioche sends it to no server. The chat's name and a short activity line go into its status file, and an agent that asks Brioche's MCP server receives them."
    static let statusLineCaption = "Session window, reset time, today's cost in Claude Code's status bar."
    static let claudeMCPCaption = "Read-only: get_usage, get_agents, get_sessions."
    static let codexHooksCaption = "Trust once with /hooks inside Codex."

    static let claudeHooksHelp = "Hooks in ~/.claude/settings.json hand each event, prompts and tool input included, to Brioche, which reads it on this Mac and sends it to no server. Each chat's name and a short activity line go into Brioche's status file, and an agent that asks Brioche's MCP server receives them. While Allow / Deny is on, Claude Code waits for the permission hook, up to two minutes when the terminal is not in front. It also waits for the hook that reports an interrupt, where there is one, and that one answers at once. It waits for no other. Brioche rewrites the file with sorted keys and two-space indentation and keeps the original as settings.json.omelette-backup."
    static let codexHooksHelp = "Seven hooks in ~/.codex/hooks.json hand each event, prompts and tool input included, to Brioche, which reads it on this Mac and sends it to no server. Each chat's name and a short activity line go into Brioche's status file, and an agent that asks Brioche's MCP server receives them. Allow / Deny work as Claude Code's do. Codex runs a hook only after you trust it once: type /hooks inside Codex."
    static let codexNotifyHelp = "notify reports a finished turn, which the hooks do not cover. The line goes above the first [table] in ~/.codex/config.toml so it stays a top-level key."
    static var statusLineHelp: String { CommandLineSettingsText.statusLineCaption }
    static var claudeMCPHelp: String { CommandLineSettingsText.mcpCaption + "\n\n" + CommandLineSettingsText.mcpClaudeCaption }
    static var codexMCPHelp: String { CommandLineSettingsText.mcpCodexCaption }

    static let permissionsHeader = "Permissions"
    static let permissionsTitle = "Answer permission requests from Brioche"
    static let permissionsCaption = "Allow / Deny show only while that terminal isn't in front. Unanswered requests go back after 2 minutes."
    static let permissionsHelp = "Allow / Deny appear on the notification and in the island only while the terminal running that agent isn't in front; otherwise Claude Code or Codex asks in the terminal as usual. A request you don't answer goes back to the terminal after two minutes."

    static let commandLineHeader = "Command line"
    static let commandTitle = AgentPaths.cliName
    static let copyPathButton = "Copy PATH line"
    static let copiedButton = "Copied"
    static let revealButton = "Reveal in Finder"
    static let commandLineFooter = "Add the PATH line to ~/.zshrc, then brioche status works from any terminal."
    /// With both command names taken there is no link to hand an installer. Hook rows use the
    /// hook helper's own link, so they stay as they were.
    static func installIsBlocked(usesCLILink: Bool, bothCLINamesForeign: Bool) -> Bool {
        usesCLILink && bothCLINamesForeign
    }

    /// Why `bin/brioche` is not ours (plan 2026-10-31-brioche-rename, R4). Another tool ships
    /// that command, and a file we did not make is left alone.
    static func commandNote(briocheIsForeign: Bool, omeletteIsForeign: Bool = false) -> SettingsCaption? {
        guard briocheIsForeign else { return nil }
        if omeletteIsForeign {
            return SettingsCaption(
                text: "bin/\(AgentPaths.cliName) and bin/\(AgentPaths.legacyCLIName) belong to other tools, so Brioche left them alone. Move one of them to turn these on.",
                token: .warning
            )
        }
        return SettingsCaption(
            text: "bin/\(AgentPaths.cliName) belongs to another tool, so Brioche left it alone. Use `\(AgentPaths.legacyCLIName)` here: it is the same tool.",
            token: .warning
        )
    }
    static var commandHelp: String { CommandLineSettingsText.pathCaption }

    static let copyStatusLineCommand = "Copy Brioche's command"
    static let copyCodexNotifyLine = "Copy Brioche's line"
    /// The installer row's context-menu item that copies the exact text Enable would
    /// write: 2.x's "What will be written" disclosure, one right-click away.
    static var copyPreviewTitle: String {
        "Copy " + CommandLineSettingsText.statusLinePreviewTitle.lowercased()
    }

    static let checking = "Checking…"

    /// An installer's state as a dot and 2.x's words; "Checking…" before the first read lands and
    /// while the read after the row's own action is on its way (`isBusy`).
    static func installStatus(_ status: HookInstallStatus?, isBusy: Bool = false) -> SettingsStatus {
        guard let status, !isBusy else { return SettingsStatus(text: checking, dot: .muted) }
        return SettingsStatus(text: AgentsSettingsText.hookStatusLabel(status), dot: AgentsSettingsText.hookStatusDot(status))
    }

    /// What Enable will write; nothing is claimed before the first read has said which command
    /// name is ours.
    static func preview(isRead: Bool, _ text: () -> String) -> String {
        isRead ? text() : checking
    }

    /// The amber line under Codex › Hooks while Codex still ignores some of them. Codex
    /// refuses a hook it has not been told to trust and says nothing, so the row says it.
    static func codexTrustNote(hooks: HookInstallStatus, trust: AgentHooksInstaller.CodexTrustStatus) -> SettingsCaption? {
        guard hooks != .notInstalled else { return nil }
        let line = AgentsSettingsText.codexTrustLine(trust)
        return line.isTrusted ? nil : SettingsCaption(text: line.text, token: .warning)
    }

    /// Under Claude Code › Hooks when Claude Code knows more events than it was given or fewer, or an
    /// older copy of it keeps some of them off.
    static func claudeHooksOffer(installed: ClaudeHookTier?, allowed: ClaudeHookAllowance) -> SettingsCaption? {
        guard let installed, let text = ClaudeHookOffer.text(installed: installed, allowed: allowed) else { return nil }
        return SettingsCaption(text: text, token: installed > allowed.tier ? .warning : .secondary)
    }

    /// Why Allow / Deny is doing nothing, from the broker's own truth table.
    static func permissionsNote(
        claude: HookInstallStatus,
        codexHooks: HookInstallStatus,
        codexTrust: AgentHooksInstaller.CodexTrustStatus
    ) -> SettingsCaption? {
        AgentsSettingsText.permissionsInactiveCaption(claude: claude, codexHooks: codexHooks, codexTrust: codexTrust)
            .map { SettingsCaption(text: $0, token: .warning) }
    }

    /// Someone else's status line, quoted so the user can decide; Brioche never overwrites it.
    static func statusLineConflictNote(_ status: HookInstallStatus) -> SettingsCaption? {
        guard case .conflict(let command) = status else { return nil }
        return SettingsCaption(text: CommandLineSettingsText.conflictCaption(command), token: .secondary)
    }

    /// Someone else's `notify` in config.toml, quoted.
    static func codexNotifyConflictNote(_ status: HookInstallStatus) -> SettingsCaption? {
        guard case .conflict(let line) = status else { return nil }
        return SettingsCaption(text: "config.toml already has a notify of its own:\n\(line)", token: .secondary)
    }

    /// Only a conflict offers to copy Brioche's own line.
    static func isConflict(_ status: HookInstallStatus) -> Bool {
        if case .conflict = status { return true }
        return false
    }

    /// What an Enable, Update or Disable that failed says.
    static func failure(_ error: Error) -> String {
        guard let error = error as? SettingsFile.Error else { return error.localizedDescription }
        switch error {
        case .unparsable(let url):
            return "\(url.lastPathComponent) isn't valid — Brioche won't overwrite a file it can't read. Fix or move it and try again."
        case .conflict(let line):
            return "Another tool already owns that setting: \(line)"
        }
    }

    /// The installer row's context-menu item (2.x's "Open settings.json" button).
    static func openFileTitle(_ url: URL) -> String {
        "Open \(url.lastPathComponent)"
    }
}

/// Settings › Integrations: 2.x Agents' hooks and permissions, and 2.x General's command
/// line, status line and MCP sections, grouped by agent.
struct IntegrationsSettingsView: View {
    /// The six installer rows, so a failure shows under the row whose action failed.
    private enum Installer: Hashable {
        case claudeHooks, statusLine, claudeMCP, codexHooks, codexNotify, codexMCP
    }

    /// What the last Enable / Update / Disable could not do, and on which row.
    private struct InstallerFailure: Equatable {
        let installer: Installer
        let message: String
    }

    @ObservedObject private var hotkeys = HotkeyStatus.shared
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var hookSupport = ClaudeHookSupport.shared

    private static let paths = IntegrationsPaths.live

    /// nil until the first read lands.
    @State private var status: IntegrationsStatus?
    /// One more full read per step: the page's appearance is the first, each action asks for one.
    @State private var refreshes = 0
    /// Rows whose action ran and whose files have not been read back yet.
    @State private var busy: Set<Installer> = []
    @State private var failure: InstallerFailure?
    @State private var copied = false

    private var helperPath: String { Self.paths.helperLink.path }
    /// The link the installers write. Empty before the first read: every button that uses it is
    /// off until then, and the previews say "Checking…".
    private var cliPath: String { status?.cliPath ?? "" }
    private var hooksOffer: SettingsCaption? {
        IntegrationsSettingsCopy.claudeHooksOffer(
            installed: status?.hooks.claudeTier, allowed: hookSupport.allowed
        )
    }

    var body: some View {
        SettingsPage(tab: .integrations) {
            claudeSection
            codexSection
            permissionsSection
            commandLineSection
        }
        .task(id: refreshes) { await readStatus() }
    }

    // MARK: - Sections

    private var claudeSection: some View {
        SettingsSection(header: IntegrationsSettingsCopy.claudeHeader) {
            installerRow(
                id: .claudeHooks,
                title: IntegrationsSettingsCopy.hooksTitle,
                caption: IntegrationsSettingsCopy.claudeHooksCaption,
                help: IntegrationsSettingsCopy.claudeHooksHelp,
                status: status?.hooks.claudeHooks,
                fileURL: AgentPaths.claudeSettingsURL,
                note: hooksOffer,
                offersUpdate: ClaudeHookOffer.hasUpdate(installed: status?.hooks.claudeTier, allowed: hookSupport.allowed),
                preview: { AgentHooksInstaller.claudePreviewJSON(helperPath: helperPath, tier: hookSupport.allowed.tier) },
                install: { try AgentHooksPrompt.installClaudeHooks() },
                remove: { try AgentHooksInstaller.removeClaude(settingsURL: AgentPaths.claudeSettingsURL, helperPath: helperPath) }
            )
            installerRow(
                id: .statusLine,
                title: IntegrationsSettingsCopy.statusLineTitle,
                caption: IntegrationsSettingsCopy.statusLineCaption,
                help: IntegrationsSettingsCopy.statusLineHelp,
                status: status?.statusLine,
                fileURL: AgentPaths.claudeSettingsURL,
                note: status.flatMap { IntegrationsSettingsCopy.statusLineConflictNote($0.statusLine) },
                noteAction: status.map { IntegrationsSettingsCopy.isConflict($0.statusLine) } == true
                    ? SettingsLinkAction(title: IntegrationsSettingsCopy.copyStatusLineCommand) {
                        copyToPasteboard(StatusLineInstaller.command(cliPath: cliPath))
                    }
                    : nil,
                preview: { StatusLineInstaller.previewJSON(cliPath: cliPath) },
                install: { try StatusLineInstaller.install(settingsURL: AgentPaths.claudeSettingsURL, cliPath: cliPath) },
                remove: { try StatusLineInstaller.remove(settingsURL: AgentPaths.claudeSettingsURL, cliPath: cliPath) }
            )
            installerRow(
                id: .claudeMCP,
                title: IntegrationsSettingsCopy.mcpTitle,
                caption: IntegrationsSettingsCopy.claudeMCPCaption,
                help: IntegrationsSettingsCopy.claudeMCPHelp,
                status: status?.claudeMCP,
                fileURL: AgentPaths.claudeConfigURL,
                preview: { MCPInstaller.claudePreviewJSON(cliPath: cliPath) },
                install: { try MCPInstaller.installClaude(configURL: AgentPaths.claudeConfigURL, cliPath: cliPath) },
                remove: { try MCPInstaller.removeClaude(configURL: AgentPaths.claudeConfigURL, cliPath: cliPath) }
            )
        }
    }

    private var codexSection: some View {
        SettingsSection(header: IntegrationsSettingsCopy.codexHeader) {
            installerRow(
                id: .codexHooks,
                title: IntegrationsSettingsCopy.hooksTitle,
                caption: IntegrationsSettingsCopy.codexHooksCaption,
                help: IntegrationsSettingsCopy.codexHooksHelp,
                status: status?.hooks.codexHooks,
                fileURL: AgentPaths.codexHooksURL,
                note: status.flatMap {
                    IntegrationsSettingsCopy.codexTrustNote(hooks: $0.hooks.codexHooks, trust: $0.hooks.codexTrust)
                },
                preview: { AgentHooksInstaller.codexHooksPreviewJSON(helperPath: helperPath) },
                install: { try AgentHooksInstaller.installCodexHooks(hooksURL: AgentPaths.codexHooksURL, helperPath: helperPath) },
                remove: { try AgentHooksInstaller.removeCodexHooks(hooksURL: AgentPaths.codexHooksURL, helperPath: helperPath) }
            )
            installerRow(
                id: .codexNotify,
                title: IntegrationsSettingsCopy.codexNotifyTitle,
                caption: nil,
                help: IntegrationsSettingsCopy.codexNotifyHelp,
                status: status?.hooks.codexNotify,
                fileURL: AgentPaths.codexConfigURL,
                note: status.flatMap { IntegrationsSettingsCopy.codexNotifyConflictNote($0.hooks.codexNotify) },
                noteAction: status.map { IntegrationsSettingsCopy.isConflict($0.hooks.codexNotify) } == true
                    ? SettingsLinkAction(title: IntegrationsSettingsCopy.copyCodexNotifyLine) {
                        copyToPasteboard(AgentHooksInstaller.codexNotifyLine(helperPath: helperPath))
                    }
                    : nil,
                preview: { AgentHooksInstaller.codexNotifyLine(helperPath: helperPath) },
                install: { try AgentHooksInstaller.installCodex(configURL: AgentPaths.codexConfigURL, helperPath: helperPath) },
                remove: { try AgentHooksInstaller.removeCodex(configURL: AgentPaths.codexConfigURL, helperPath: helperPath) }
            )
            installerRow(
                id: .codexMCP,
                title: IntegrationsSettingsCopy.mcpTitle,
                caption: nil,
                help: IntegrationsSettingsCopy.codexMCPHelp,
                status: status?.codexMCP,
                fileURL: AgentPaths.codexConfigURL,
                preview: { MCPInstaller.codexPreview(cliPath: cliPath) },
                install: { try MCPInstaller.installCodex(configURL: AgentPaths.codexConfigURL, cliPath: cliPath) },
                remove: { try MCPInstaller.removeCodex(configURL: AgentPaths.codexConfigURL, cliPath: cliPath) }
            )
        }
    }

    private var permissionsSection: some View {
        SettingsSection(header: IntegrationsSettingsCopy.permissionsHeader) {
            SettingsRow(
                title: IntegrationsSettingsCopy.permissionsTitle,
                caption: IntegrationsSettingsCopy.permissionsCaption,
                // `PermissionBroker.featureIsUsable` holds nothing unless one agent's hooks
                // match this build's template; a 2.1 install needs one Update, and a Codex
                // hook its one-time trust.
                note: status.flatMap {
                    IntegrationsSettingsCopy.permissionsNote(
                        claude: $0.hooks.claudeHooks, codexHooks: $0.hooks.codexHooks, codexTrust: $0.hooks.codexTrust
                    )
                },
                help: IntegrationsSettingsCopy.permissionsHelp
            ) {
                SettingsSwitch(label: IntegrationsSettingsCopy.permissionsTitle, isOn: $settings.agentsAnswerPermissions)
            }
            SettingsRow(
                title: HotkeyCopy.answersTitle,
                caption: HotkeyCopy.answersCaption,
                note: HotkeyCopy.answersNote(
                    isOn: settings.answerHotkeysEnabled, requestsAreHeld: settings.agentsAnswerPermissions,
                    refusals: hotkeys.refusals
                ),
                help: HotkeyCopy.answersHelp
            ) {
                SettingsSwitch(label: HotkeyCopy.answersTitle, isOn: $settings.answerHotkeysEnabled)
            }
        }
    }

    private var commandLineSection: some View {
        SettingsSection(
            header: IntegrationsSettingsCopy.commandLineHeader,
            footer: IntegrationsSettingsCopy.commandLineFooter
        ) {
            SettingsRow(
                title: IntegrationsSettingsCopy.commandTitle,
                caption: SettingsCopy.tildePath(
                    AgentPaths.binURL.path, home: FileManager.default.homeDirectoryForCurrentUser.path
                ),
                note: status.flatMap {
                    IntegrationsSettingsCopy.commandNote(
                        briocheIsForeign: $0.briocheIsForeign, omeletteIsForeign: $0.omeletteIsForeign
                    )
                },
                help: IntegrationsSettingsCopy.commandHelp
            ) {
                Button(copied ? IntegrationsSettingsCopy.copiedButton : IntegrationsSettingsCopy.copyPathButton) {
                    copyPathLine()
                }
                .buttonStyle(.settings)
                .help(CommandLineSettingsText.pathExportLine)
                Button(IntegrationsSettingsCopy.revealButton) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: cliPath)])
                }
                .buttonStyle(.settings)
                .disabled(status?.cliExists != true)
            }
        }
    }

    // MARK: - Rows

    /// One installer: its state as a dot and words, then Enable / Update / Disable as 2.x
    /// decided them (`CommandLineSettingsText`). If its last action failed, the message
    /// wraps in full under the row (2.x's words, `IntegrationsSettingsCopy.failure`). The
    /// row's context menu opens the file it writes and copies what Enable would write there
    /// (`preview`, built only on click).
    private func installerRow(
        id: Installer,
        title: String,
        caption: String?,
        help: String,
        status installed: HookInstallStatus?,
        fileURL: URL,
        note: SettingsCaption? = nil,
        noteAction: SettingsLinkAction? = nil,
        offersUpdate: Bool = false,
        preview: @escaping () -> String,
        install: @escaping () throws -> Void,
        remove: @escaping () throws -> Void
    ) -> some View {
        let isBusy = busy.contains(id)
        return SettingsRow(
            title: title,
            caption: caption,
            note: note,
            noteAction: noteAction,
            error: failure?.installer == id ? failure?.message : nil,
            help: help,
            preview: SettingsPreview(
                title: CommandLineSettingsText.statusLinePreviewTitle,
                text: { IntegrationsSettingsCopy.preview(isRead: status != nil, preview) }
            )
        ) {
            SettingsStatusLabel(status: IntegrationsSettingsCopy.installStatus(installed, isBusy: isBusy))
            if let installed {
                if let installTitle = CommandLineSettingsText.installButtonTitle(installed, offersUpdate: offersUpdate) {
                    Button(installTitle) { run(install, on: id) }
                        .buttonStyle(.settings)
                        .disabled(
                            isBusy || !CommandLineSettingsText.installButtonIsEnabled(installed)
                                || IntegrationsSettingsCopy.installIsBlocked(
                                    usesCLILink: [.statusLine, .claudeMCP, .codexMCP].contains(id),
                                    bothCLINamesForeign: status?.bothCLINamesForeign == true
                                )
                        )
                }
                if CommandLineSettingsText.showsDisableButton(installed) {
                    Button(CommandLineSettingsText.disableButtonTitle) { run(remove, on: id) }
                        .buttonStyle(.settings)
                        .disabled(isBusy)
                }
            }
        }
        .contextMenu {
            Button(IntegrationsSettingsCopy.openFileTitle(fileURL)) {
                NSWorkspace.shared.open(fileURL)
            }
            .disabled(status?.existingFiles.contains(fileURL) != true)
            Button(IntegrationsSettingsCopy.copyPreviewTitle) {
                copyToPasteboard(preview())
            }
            .disabled(status == nil)
        }
    }

    // MARK: - Actions

    /// Runs an installer action. A success clears any failure on the page, as 2.x did;
    /// a failure is kept with the row it happened on.
    private func run(_ action: () throws -> Void, on installer: Installer) {
        do {
            try action()
            failure = nil
        } catch {
            failure = InstallerFailure(installer: installer, message: IntegrationsSettingsCopy.failure(error))
        }
        busy.insert(installer)
        refreshes += 1
    }

    private func copyPathLine() {
        copyToPasteboard(CommandLineSettingsText.pathExportLine)
        copied = true
        // Confirmation, not a state: the button's own name comes back after a beat.
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            copied = false
        }
    }

    private func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// One read of everything, then the small hook files every 2 s while the page is up, as 2.x's
    /// Agents tab did, so an edit in another window shows here. All off the main thread. A newer
    /// refresh cancels this task, so an older answer is dropped.
    private func readStatus() async {
        let paths = Self.paths
        let read = await Task.detached(priority: .userInitiated) { IntegrationsStatus.read(paths: paths) }.value
        guard !Task.isCancelled else { return }
        status = read
        busy = []
        while !Task.isCancelled {
            try? await Task.sleep(for: IntegrationsHookStatus.cadence)
            guard !Task.isCancelled else { return }
            let hooks = await Task.detached(priority: .utility) { IntegrationsHookStatus.read(paths: paths) }.value
            guard !Task.isCancelled else { return }
            status?.hooks = hooks
        }
    }
}

#if DEBUG
// A long failure must stay whole at the width a 780 pt window gives the page: 780 − 2 × 10
// inset − 196 sidebar − 30 − 28 gutters = 506 pt. The real app cannot be made to fail
// without breaking a config file the owner uses, so this injects two real messages: the
// system's refusal to write a file, and 2.x's "isn't valid" recovery sentence.
#Preview("Integrations — long failure") {
    let pageWidth = SettingsWindowLayout.width - 2 * SettingsWindowLayout.windowInset
        - SettingsSidebarRules.width - SettingsWindowLayout.columnLeading - SettingsWindowLayout.columnTrailing
    let refused = CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: "/Users/tester/.codex/hooks.json"])
    let unreadable = SettingsFile.Error.unparsable(URL(fileURLWithPath: "/Users/tester/.codex/config.toml"))
    SettingsSection(header: IntegrationsSettingsCopy.codexHeader) {
        SettingsRow(
            title: IntegrationsSettingsCopy.hooksTitle,
            caption: IntegrationsSettingsCopy.codexHooksCaption,
            error: IntegrationsSettingsCopy.failure(refused)
        ) {
            SettingsStatusLabel(status: IntegrationsSettingsCopy.installStatus(.notInstalled))
            Button(CommandLineSettingsText.installButtonTitle(.notInstalled) ?? "") {}
                .buttonStyle(.settings)
        }
        SettingsRow(
            title: IntegrationsSettingsCopy.mcpTitle,
            error: IntegrationsSettingsCopy.failure(unreadable)
        ) {
            SettingsStatusLabel(status: IntegrationsSettingsCopy.installStatus(.installed))
            Button(CommandLineSettingsText.disableButtonTitle) {}
                .buttonStyle(.settings)
        }
    }
    .frame(width: pageWidth)
    .padding()
}
#endif
