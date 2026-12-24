import SwiftUI

/// Settings › Advanced's words and rules (`Settings-Advanced(-Light).dc.html`). The 2.x
/// captions the mockup cut to one line are kept as hover help.
enum AdvancedSettingsCopy {
    static let keychainHeader = "Claude keychain"
    static let keychainTitle = "Request keychain access now"
    static let keychainCaption = "Use it if Claude shows errors right after an install. Click Always Allow."
    static let keychainHelp = "Shows the macOS dialog for the Claude Code-credentials item immediately, skipping the hourly retry limit — use it if Claude shows errors right after an install. Click Always Allow in the dialog."
    static let keychainButton = "Request"
    static let keychainAsking = "Waiting for macOS"

    static let adminHeader = "Admin API, Enterprise only"
    static let preferAdminTitle = "Prefer Admin API when available"
    static let adminKeyTitle = "API key"
    static let adminKeyLabel = "Admin API key"
    static let adminKeyPlaceholder = "sk-ant-admin01-…"
    static let adminHelp = "Only needed for Anthropic Team/Enterprise organisations. Personal Pro/Max accounts use the Claude Code OAuth token automatically."
    static let saveButton = "Save"
    static let deleteButton = "Delete"
    static let deleteConfirmTitle = "Delete the Admin API key?"
    static let deleteConfirmButton = "Delete key"
    static let deleteConfirmMessage = "Brioche removes it from your keychain and stops showing the organisation's figures. The key itself keeps working; to use it here again, paste it again."
    static let maskedPrefixLength = 14

    static let budgetHeader = "Budget and API"
    static let budgetTitle = "Weekly budget, pay-as-you-go"
    static let budgetCaption = "$0 shows dollars only, no percentage."
    static let budgetHelp = "For pay-as-you-go accounts without session limits: local CLI spend is measured against this budget — bars, thresholds and notifications work off the percentage. Set to $0 to just show the dollar figure."
    static let budgetLabel = "Weekly budget"
    static let budgetPlaceholder = "0"
    static let betaTitle = "Anthropic beta flag"
    static let betaHelp = "Only change if Anthropic ships a new value and the OAuth endpoint starts returning 401. Default: oauth-2025-04-20."
    static let betaPlaceholder = "anthropic-beta"
    /// The mockup's field widths.
    static let adminKeyWidth: CGFloat = 180
    static let budgetWidth: CGFloat = 90
    static let betaWidth: CGFloat = 170

    static let diagnosticsHeader = "Diagnostics"
    static let messagesTitle = "Agent messages"
    static let messagesHelp = "Received counts messages the helper delivered; dropped counts messages the socket could not decode. Zero received with hooks installed usually means Brioche was restarted after the last agent started — the next prompt re-registers it."
    static let lastEventTitle = "Last event"
    static let permissionRequestsTitle = "Permission requests"
    static let helperTitle = "Helper"

    static let resetHeader = "Reset"
    static let replayTitle = "Replay welcome tour"
    static let replayButton = "Replay"
    static let resetTitle = "Reset all settings"
    static let resetCaption = "Providers, alerts, menu bar, island and more. Launch at login and your Admin API key stay."
    static let resetButton = "Reset"
    static let resetConfirmTitle = "Reset all settings?"
    static let resetConfirmButton = "Reset everything"
    static let cancelButton = "Cancel"

    static var resetConfirmMessage: String {
        let categories = SettingsResetCategory.allCases.map(\.rawValue).joined(separator: ", ")
        return "These go back to their defaults: \(categories). Launch at login, update checks, the integrations, the names you gave your projects, where the windows are and the Dashboard's other view choices stay as they are. Your saved Admin API key is not touched."
    }

    static let keepAwakeResetTitle = "Reset keep awake"
    static let keepAwakeResetButton = "Reset"
    static let keepAwakeResetHelp = "Ends keep awake, clears the sleep flag, removes the helper from Login Items and puts the battery floor, the heat guard and the last duration back. Asks for an administrator password only when the helper cannot clear the flag itself."
    static let keepAwakeResetConfirmTitle = "Reset keep awake?"
    static let keepAwakeResetConfirmButton = "Reset keep awake"
    static let keepAwakeResetConfirmMessage = "Keep awake ends now, the sleep flag is cleared and the helper is removed from Login Items, so the next Apply needs its approval again. The battery floor, the heat guard and the last duration go back to their defaults. An administrator password is asked for only if the helper cannot clear the flag."

    /// The line under Reset keep awake: what `pmset -g` says about the sleep flag (keep-awake
    /// spec 2026-10-26, § UI), and after a reset that could not finish, that the Mac is not
    /// back to normal yet (review C1). Nothing before the flag was read.
    static func keepAwakeFlagNote(_ reading: KeepAwakeFlagReading?, resetIncomplete: Bool) -> SettingsCaption? {
        guard let reading else { return nil }
        switch (reading, resetIncomplete) {
        case (.cleared, false):
            return SettingsCaption(text: "Sleep flag off (SleepDisabled 0)", token: .secondary)
        case (.neverSet, false):
            return SettingsCaption(text: "Sleep flag never set", token: .secondary)
        case (.set, false):
            return SettingsCaption(text: "Sleep flag on (SleepDisabled 1): this Mac does not sleep", token: .warning)
        case (.unreadable, false):
            return SettingsCaption(text: "Sleep flag unknown: pmset did not answer", token: .secondary)
        case (.set, true):
            return SettingsCaption(text: "Sleep flag on (SleepDisabled 1): the Mac is not back to normal yet. Press Reset again.", token: .warning)
        case (.unreadable, true):
            return SettingsCaption(text: "Sleep flag unknown: pmset did not answer. The Mac may not be back to normal yet; press Reset again.", token: .warning)
        case (.cleared, true):
            return SettingsCaption(text: "Sleep flag off (SleepDisabled 0), but the helper is still in Login Items. Press Reset again.", token: .warning)
        case (.neverSet, true):
            return SettingsCaption(text: "Sleep flag never set, but the helper is still in Login Items. Press Reset again.", token: .warning)
        }
    }

    /// The line a request leaves: green on success, amber with the system's words on failure.
    static func keychainNote(_ phase: ClaudeKeychainAccessModel.Phase) -> SettingsCaption? {
        switch phase {
        case .idle, .asking: return nil
        case .granted: return SettingsCaption(text: "Access granted", token: .okText)
        case .failed(let message): return SettingsCaption(text: "Failed: \(message)", token: .warning)
        }
    }

    /// "Saved: sk-ant-admin01…" or "Not set": never the whole key.
    static func maskedKey(_ key: String?) -> String {
        guard let key, !key.isEmpty else { return "Not set" }
        return "Saved: \(key.prefix(maskedPrefixLength))…"
    }

    /// Delete is offered only when there is a key to delete.
    static func hasSavedKey(_ key: String?) -> Bool {
        !(key ?? "").isEmpty
    }

    /// What a press of Save leaves in the field and under the row.
    struct AdminKeySave: Equatable, Sendable {
        let draft: String
        let error: String?
    }

    /// Save writes on the main thread under the lock the keychain dialog holds while it is up.
    static func canSave(draft: String, isAsking: Bool) -> Bool {
        !draft.isEmpty && !isAsking
    }

    static func saveAdminKey(draft: String, save: (String) throws -> Void) -> AdminKeySave {
        do {
            try save(draft)
            return AdminKeySave(draft: "", error: nil)
        } catch {
            return AdminKeySave(draft: draft, error: "The key was not saved: \(error.localizedDescription)")
        }
    }

    /// Delete waits for the same lock.
    static func canDelete(isAsking: Bool) -> Bool {
        !isAsking
    }

    /// The line a press of Delete key leaves under the row; nil once the key is gone. `deleted`
    /// runs only then: after a failure the key is still there, and looking it up in a locked
    /// keychain would turn its mask into "Not set" and take Delete away.
    static func deleteAdminKey(delete: () throws -> Void, deleted: () -> Void) -> String? {
        do {
            try delete()
        } catch {
            return "The key was not deleted: \(error.localizedDescription)"
        }
        deleted()
        return nil
    }

    /// "12 received · 0 dropped".
    static func messages(received: Int, dropped: Int) -> String {
        "\(received) received · \(dropped) dropped"
    }

    /// "4m ago", or "—" before the first event.
    static func lastEvent(_ date: Date?, now: Date) -> String {
        guard let date else { return "—" }
        return DurationCopy.ago(date, now: now)
    }

    /// 2.x Agents › Permissions' four counters on one line.
    static func permissionRequests(pending: Int, answered: Int, expired: Int, released: Int) -> String {
        "\(pending) pending · \(answered) answered · \(expired) expired · \(released) released to terminal"
    }

    /// "omelette-hook v2".
    static func helper(version: Int) -> String {
        "\(AgentPaths.helperName) v\(version)"
    }

    /// "Socket ~/Library/Application Support/UsageTracker/agent.sock".
    static func socketCaption(path: String, home: String) -> String {
        "Socket \(SettingsCopy.tildePath(path, home: home))"
    }

    /// The socket's start error, 2.x's red "Socket status" row, as a red line.
    static func socketErrorNote(_ error: String?) -> SettingsCaption? {
        guard let text = error?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return SettingsCaption(text: text, token: .critical)
    }
}

/// Settings › Advanced: 2.x Account's keychain, Admin API and budget sections, 2.x
/// Advanced's beta flag, tour and reset, and 2.x Agents' diagnostics.
struct AdvancedSettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var sessions = AgentSessionStore.shared
    /// Reset keep awake's caption reads the flag from here (keep-awake spec 2026-10-26, § UI).
    @ObservedObject private var keepAwake = KeepAwakeModel.shared
    @ObservedObject private var keychainAccess = ClaudeKeychainAccessModel.shared

    @State private var adminKeyDraft = ""
    /// Why the last Save or Delete did not, until the field is typed in again.
    @State private var adminKeyError: String?
    @State private var savedAdminKeyMasked = AdvancedSettingsCopy.maskedKey(nil)
    @State private var hasSavedAdminKey = false
    @State private var showsDeleteKeyConfirmation = false
    @State private var showsResetConfirmation = false
    @State private var showsKeepAwakeResetConfirmation = false
    @State private var received = 0
    @State private var dropped = 0
    @State private var permissionPending = 0
    @State private var permissionAnswered = 0
    @State private var permissionExpired = 0
    @State private var permissionReleased = 0

    var body: some View {
        SettingsPage(tab: .advanced) {
            keychain
            adminAPI
            budgetAndAPI
            diagnostics
            reset
        }
        .onAppear { keychainAccess.forgetFailure() }
        .task { await updateMaskedKey() }
        .task { await pollDiagnostics() }
        .task { await KeepAwakeModel.shared.readFlag() }
    }

    // MARK: - Sections

    private var keychain: some View {
        SettingsSection(header: AdvancedSettingsCopy.keychainHeader) {
            SettingsRow(
                title: AdvancedSettingsCopy.keychainTitle,
                caption: AdvancedSettingsCopy.keychainCaption,
                note: AdvancedSettingsCopy.keychainNote(keychainAccess.phase),
                help: AdvancedSettingsCopy.keychainHelp
            ) {
                if keychainAccess.isAsking {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(AdvancedSettingsCopy.keychainAsking)
                }
                Button(AdvancedSettingsCopy.keychainButton) { Task { await keychainAccess.requestAccess() } }
                    .buttonStyle(.settings)
                    .disabled(keychainAccess.isAsking)
            }
        }
    }

    private var adminAPI: some View {
        SettingsSection(header: AdvancedSettingsCopy.adminHeader) {
            SettingsSwitchRow(title: AdvancedSettingsCopy.preferAdminTitle, isOn: $settings.preferAdminWhenAvailable)
            SettingsRow(
                title: AdvancedSettingsCopy.adminKeyTitle,
                caption: savedAdminKeyMasked,
                error: adminKeyError,
                help: AdvancedSettingsCopy.adminHelp
            ) {
                SecureField(AdvancedSettingsCopy.adminKeyPlaceholder, text: $adminKeyDraft)
                    .modifier(SettingsFieldStyle(width: AdvancedSettingsCopy.adminKeyWidth, monospaced: true))
                    .accessibilityLabel(AdvancedSettingsCopy.adminKeyLabel)
                    // Typing starts a new attempt; a success empties the field and lands here too.
                    .onChange(of: adminKeyDraft) { _, _ in adminKeyError = nil }
                Button(AdvancedSettingsCopy.saveButton, action: saveAdminKey)
                    .buttonStyle(.settings)
                    .disabled(!AdvancedSettingsCopy.canSave(draft: adminKeyDraft, isAsking: keychainAccess.isAsking))
                if hasSavedAdminKey {
                    Button {
                        showsDeleteKeyConfirmation = true
                    } label: {
                        Text(AdvancedSettingsCopy.deleteButton)
                            .foregroundStyle(.omWords(SettingsRowRules.destructiveLabel))
                    }
                    .buttonStyle(.settings)
                    .disabled(!AdvancedSettingsCopy.canDelete(isAsking: keychainAccess.isAsking))
                    .confirmationDialog(
                        AdvancedSettingsCopy.deleteConfirmTitle,
                        isPresented: $showsDeleteKeyConfirmation,
                        titleVisibility: .visible
                    ) {
                        Button(AdvancedSettingsCopy.deleteConfirmButton, role: .destructive, action: deleteAdminKey)
                        Button(AdvancedSettingsCopy.cancelButton, role: .cancel) {}
                    } message: {
                        Text(AdvancedSettingsCopy.deleteConfirmMessage)
                    }
                }
            }
        }
    }

    private var budgetAndAPI: some View {
        SettingsSection(header: AdvancedSettingsCopy.budgetHeader) {
            SettingsRow(
                title: AdvancedSettingsCopy.budgetTitle,
                caption: AdvancedSettingsCopy.budgetCaption,
                help: AdvancedSettingsCopy.budgetHelp
            ) {
                TextField(
                    AdvancedSettingsCopy.budgetPlaceholder,
                    value: $settings.claudeWeeklyBudgetUSD,
                    format: .currency(code: "USD").precision(.fractionLength(0))
                )
                .multilineTextAlignment(.trailing)
                .modifier(SettingsFieldStyle(width: AdvancedSettingsCopy.budgetWidth))
                .accessibilityLabel(AdvancedSettingsCopy.budgetLabel)
                .onSubmit { AppState.shared.refreshNow() }
            }
            SettingsRow(title: AdvancedSettingsCopy.betaTitle, help: AdvancedSettingsCopy.betaHelp) {
                TextField(AdvancedSettingsCopy.betaPlaceholder, text: $settings.anthropicBetaHeader)
                    .autocorrectionDisabled()
                    .modifier(SettingsFieldStyle(width: AdvancedSettingsCopy.betaWidth, monospaced: true))
                    .accessibilityLabel(AdvancedSettingsCopy.betaTitle)
            }
        }
    }

    private var diagnostics: some View {
        SettingsSection(header: AdvancedSettingsCopy.diagnosticsHeader) {
            SettingsRow(title: AdvancedSettingsCopy.messagesTitle, help: AdvancedSettingsCopy.messagesHelp) {
                SettingsValueText(text: AdvancedSettingsCopy.messages(received: received, dropped: dropped))
            }
            SettingsRow(title: AdvancedSettingsCopy.lastEventTitle) {
                SettingsValueText(text: AdvancedSettingsCopy.lastEvent(sessions.lastEventAt, now: Date()))
            }
            SettingsRow(title: AdvancedSettingsCopy.permissionRequestsTitle) {
                SettingsValueText(text: AdvancedSettingsCopy.permissionRequests(
                    pending: permissionPending,
                    answered: permissionAnswered,
                    expired: permissionExpired,
                    released: permissionReleased
                ))
            }
            SettingsRow(
                title: AdvancedSettingsCopy.helperTitle,
                caption: AdvancedSettingsCopy.socketCaption(
                    path: AgentPaths.socketURL.path, home: FileManager.default.homeDirectoryForCurrentUser.path
                ),
                note: AdvancedSettingsCopy.socketErrorNote(AgentChannel.shared.startError)
            ) {
                SettingsValueText(text: AdvancedSettingsCopy.helper(version: AgentPaths.helperVersion))
            }
        }
    }

    private var reset: some View {
        SettingsSection(header: AdvancedSettingsCopy.resetHeader) {
            SettingsRow(title: AdvancedSettingsCopy.replayTitle) {
                Button(AdvancedSettingsCopy.replayButton) {
                    settings.forgetTourSeen()
                    NotificationCenter.default.post(name: .replayOnboarding, object: nil)
                }
                .buttonStyle(.settings)
            }
            // Asks first, like Reset all settings (owner, 2026-10-26): it removes the helper,
            // and the next Apply needs the Login Items approval again.
            SettingsRow(
                title: AdvancedSettingsCopy.keepAwakeResetTitle,
                note: AdvancedSettingsCopy.keepAwakeFlagNote(keepAwake.flag, resetIncomplete: keepAwake.resetIncomplete),
                error: keepAwake.resetFailure.map(KeepAwakeFailureCopy.text),
                help: AdvancedSettingsCopy.keepAwakeResetHelp
            ) {
                Button {
                    showsKeepAwakeResetConfirmation = true
                } label: {
                    Text(AdvancedSettingsCopy.keepAwakeResetButton)
                        .foregroundStyle(.omWords(SettingsRowRules.destructiveLabel))
                }
                .buttonStyle(.settings)
                .disabled(keepAwake.isWorking)
                .confirmationDialog(
                    AdvancedSettingsCopy.keepAwakeResetConfirmTitle,
                    isPresented: $showsKeepAwakeResetConfirmation,
                    titleVisibility: .visible
                ) {
                    Button(AdvancedSettingsCopy.keepAwakeResetConfirmButton, role: .destructive) {
                        Task { await keepAwake.reset() }
                    }
                    Button(AdvancedSettingsCopy.cancelButton, role: .cancel) {}
                } message: {
                    Text(AdvancedSettingsCopy.keepAwakeResetConfirmMessage)
                }
            }
            SettingsRow(title: AdvancedSettingsCopy.resetTitle, caption: AdvancedSettingsCopy.resetCaption) {
                Button {
                    showsResetConfirmation = true
                } label: {
                    Text(AdvancedSettingsCopy.resetButton)
                        .foregroundStyle(.omWords(SettingsRowRules.destructiveLabel))
                }
                .buttonStyle(.settings)
                .confirmationDialog(
                    AdvancedSettingsCopy.resetConfirmTitle,
                    isPresented: $showsResetConfirmation,
                    titleVisibility: .visible
                ) {
                    Button(AdvancedSettingsCopy.resetConfirmButton, role: .destructive, action: resetEverything)
                    Button(AdvancedSettingsCopy.cancelButton, role: .cancel) {}
                } message: {
                    Text(AdvancedSettingsCopy.resetConfirmMessage)
                }
            }
        }
    }

    // MARK: - Actions

    private func saveAdminKey() {
        guard AdvancedSettingsCopy.canSave(draft: adminKeyDraft, isAsking: keychainAccess.isAsking) else { return }
        let result = AdvancedSettingsCopy.saveAdminKey(draft: adminKeyDraft, save: { try KeychainStore.saveAdminKey($0) })
        adminKeyDraft = result.draft
        adminKeyError = result.error
        Task { await updateMaskedKey() }
        AppState.shared.refreshNow()
    }

    private func deleteAdminKey() {
        guard AdvancedSettingsCopy.canDelete(isAsking: keychainAccess.isAsking) else { return }
        adminKeyError = AdvancedSettingsCopy.deleteAdminKey(delete: { try KeychainStore.deleteAdminKey() }, deleted: {
            Task { await updateMaskedKey() }
            AppState.shared.refreshNow()
        })
    }

    /// The key itself is never kept in the view: only its mask and whether there is one. Off the
    /// main thread: the read waits while the keychain dialog of the row above is up.
    private func updateMaskedKey() async {
        let key = await Task.detached(priority: .userInitiated) { KeychainStore.loadAdminKey() }.value
        savedAdminKeyMasked = AdvancedSettingsCopy.maskedKey(key)
        hasSavedAdminKey = AdvancedSettingsCopy.hasSavedKey(key)
    }

    private func resetEverything() {
        settings.resetToDefaults()
        // The floor and heat switches just went back to their defaults; an armed helper hears
        // both at once.
        Task { await KeepAwakeModel.shared.allSettingsWereReset() }
        AppState.shared.restartTimer()
        AppState.shared.refreshNow()
    }

    /// The counters live on plain objects, not on an ObservableObject, so the page
    /// re-reads them while it is on screen; `.task` cancels this when it is not.
    private func pollDiagnostics() async {
        while !Task.isCancelled {
            received = AgentDiagnostics.server?.receivedCount ?? 0
            dropped = AgentDiagnostics.server?.droppedCount ?? 0
            let broker = PermissionBroker.shared
            permissionPending = broker.pending.count
            permissionAnswered = broker.answeredCount
            permissionExpired = broker.expiredCount
            permissionReleased = broker.releasedForPresenceCount
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }
}
