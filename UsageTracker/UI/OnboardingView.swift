import SwiftUI
import UserNotifications

/// The tour's pages, in order.
enum OnboardingPage: Int, CaseIterable {
    case welcome, permissions, agents, pet, ready
}

/// The tour's words: the welcome, and the tip that depends on the displays (spec 2026-11-03
/// § Status item).
enum OnboardingCopy {
    /// The first page's promise, every provider named (spec 2026-11-10 § Surfaces).
    static let welcome = "Brioche watches your AI usage limits in real time, from the notch or the menu bar — Claude, Codex, Grok, Antigravity, Mistral — so you never get surprised by hitting a limit mid-task."

    /// After "Click" on the last page: the island wherever a display shows it — a notch or a pill —
    /// else the menu bar icon, which is always shown then. Opening the app again opens the island
    /// too (`ReopenRules`).
    static func openTip(islandDisplayAttached: Bool) -> String {
        islandDisplayAttached
            ? "the island at the top of the screen, or open Brioche again"
            : "the menu bar icon to open Brioche"
    }

    /// The agents page's card.
    static let agentsDescription = "Brioche can also show which Claude Code sessions are running, which one is **waiting for your approval**, and take you back to it in one click. Turning this on adds eight hooks to `~/.claude/settings.json` that call a small helper inside Brioche. \(IntegrationsSettingsCopy.claudeHooksCaption) Claude Code never waits on seven of the hooks; with the switch below on, the permission hook holds a request for up to two minutes while the terminal is not in front, so you can answer it here. \(SettingsPath.path(.integrations)) shows the exact JSON, adds Codex, and removes all of it again."

    /// The agents page's button.
    static func hooksButton(_ status: HookInstallStatus) -> String {
        switch status {
        case .installed: return "Installed"
        case .outdated: return "Update"
        case .notInstalled, .conflict: return AgentListCopy.installHooks
        }
    }

    /// Under the last page's Launch at login switch.
    static func temporaryCopyNote(isTemporaryCopy: Bool, isOn: Bool) -> String? {
        guard isTemporaryCopy, !isOn else { return nil }
        return "Off here: this copy runs from a disk image or a temporary folder. Move Brioche to Applications, then switch it on in \(SettingsPath.path(.general))."
    }
}

struct OnboardingView: View {
    /// Whether a display shows the island, for the last page's Click tip (spec 2026-11-10 § A).
    @ObservedObject private var presence = IslandDisplayPresence.shared
    @State private var page: Int
    /// The broker reads the same key at each request (`PermissionBroker`).
    @AppStorage(SettingsStore.agentsAnswerPermissionsKey) private var answersPermissions = SettingsStore.Defaults.agentsAnswerPermissions
    @ObservedObject private var loginItem = LoginItemModel.shared
    /// What the user set on the last page; nil until they touch it. Applied by Start tracking
    /// (`OnboardingRules.finish`), not when it is flipped.
    @State private var launchAtLoginChoice: Bool?

    private static let isTemporaryCopy = LoginItemRules.isTemporaryCopy(bundlePath: Bundle.main.bundlePath)

    private var launchAtLogin: Bool {
        launchAtLoginChoice ?? OnboardingRules.launchAtLoginDefault(
            status: loginItem.status, offeredBefore: SettingsStore.shared.launchAtLoginOffered,
            isTemporaryCopy: Self.isTemporaryCopy
        )
    }

    /// Start tracking has acted and the page stayed (`OnboardingRules.finish`).
    @State private var hasStarted = false

    private func pressLastButton() {
        guard !hasStarted else { return onFinish() }
        hasStarted = !OnboardingRules.finish(launchAtLogin: launchAtLogin, loginItem: loginItem, close: onFinish)
    }

    /// Before Start tracking the switch is a choice; after it, the login item itself.
    private var launchAtLoginSwitch: Binding<Bool> {
        Binding(
            get: { hasStarted ? loginItem.isOn : launchAtLogin },
            set: { wanted in
                if hasStarted { loginItem.set(wanted) } else { launchAtLoginChoice = wanted }
            }
        )
    }
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    /// Background polling never prompts, so the keychain dialog has to be asked for
    /// explicitly — here on first run, or from Settings later.
    /// Whether Brioche can read Claude Code's item now, without a dialog. Not the token copy:
    /// since spec 2026-10-25 § Package 2 that lives in memory and is empty at every launch.
    @State private var keychainGranted = Self.keychainGranted(ClaudeKeychainReader.readItemSilently())
    @State private var keychainError: String?
    @State private var agentHooks: HookInstallStatus = .notInstalled
    @State private var agentHooksError: String?
    /// Closes the tour's window; the close marks the tour seen (`OnboardingWindowController`).
    let onFinish: () -> Void

    /// `page` is a parameter only so each page can be previewed on its own; the
    /// app always starts the tour at the beginning.
    init(page: Int = 0, onFinish: @escaping () -> Void) {
        _page = State(initialValue: page)
        self.onFinish = onFinish
    }

    private let totalPages = OnboardingPage.allCases.count
    private var currentPage: OnboardingPage { OnboardingPage(rawValue: page) ?? .ready }

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 40)
                .padding(.top, 40)

            HStack(spacing: OMSpacing.s) {
                ForEach(0..<totalPages, id: \.self) { i in
                    Circle()
                        .fill(i == page ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, OMSpacing.m)
            .padding(.vertical, OMSpacing.xs)
            .liquidGlass(in: Capsule())
            .padding(.vertical, OMSpacing.s)

            Divider()

            HStack {
                if OnboardingRules.showsBack(page: currentPage) {
                    Button("Back") {
                        withAnimation { page -= 1 }
                    }
                    .glassButtonStyle()
                }
                if OnboardingRules.showsSkip(page: currentPage) {
                    Button("Skip", action: onFinish)
                        .keyboardShortcut(OnboardingRules.skipShortcut)
                        .glassButtonStyle()
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if page < totalPages - 1 {
                    Button("Continue") {
                        withAnimation { page += 1 }
                    }
                    .keyboardShortcut(OnboardingRules.forwardShortcut)
                    .glassProminentButtonStyle()
                } else {
                    Button(OnboardingRules.lastButton(afterStart: hasStarted), action: pressLastButton)
                        .keyboardShortcut(OnboardingRules.forwardShortcut)
                        .glassProminentButtonStyle()
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 520, height: 480)
    }

    @ViewBuilder
    private var content: some View {
        switch OnboardingPage(rawValue: page) {
        case .welcome: welcomePage
        case .permissions: permissionsPage
        case .agents: agentsPage
        case .pet: petPage
        case .ready, nil: readyPage
        }
    }

    private var welcomePage: some View {
        VStack(spacing: OMSpacing.xl) {
            HStack(spacing: OMSpacing.l) {
                // The real app icon (the omelette), not a drawn stand-in — it
                // tracks icon updates for free.
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 84, height: 84)
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
                // The gauge the whole product is built on, at a comfortable
                // reading — the first screen shows what it is about to do.
                OMRing(used: 37, mode: .used, size: .hero)
            }
            Text("Welcome to Brioche")
                .font(OMFont.screenTitle)
            Text(OnboardingCopy.welcome)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
            Spacer()
        }
    }

    private var permissionsPage: some View {
        VStack(alignment: .leading, spacing: OMSpacing.l) {
            Text("Two permissions")
                .font(OMFont.screenTitle)

            card {
                permissionRow(
                    icon: "key.fill",
                    title: "Keychain access",
                    description: Self.keychainDescription
                )

                HStack(spacing: OMSpacing.s) {
                    OMChip(
                        text: keychainGranted ? "Access granted" : "Not granted yet",
                        tint: keychainGranted ? .green : .orange
                    )
                    Spacer()
                    Button(keychainGranted ? "Re-check" : "Grant access") {
                        requestKeychainAccess()
                    }
                    .glassButtonStyle()
                }

                if let keychainError {
                    Text(keychainError)
                        .font(OMFont.caption)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
            }

            card {
                permissionRow(
                    icon: "bell.fill",
                    title: "Notifications",
                    description: "Alerts at 80% / 95% of any limit, plus an optional daily summary. You can opt out in Settings."
                )

                HStack(spacing: OMSpacing.s) {
                    OMChip(text: notificationStatusLabel, tint: notificationStatusColor)
                    Spacer()
                    Button(notificationButtonLabel) {
                        handleNotificationButton()
                    }
                    .glassButtonStyle()
                }
            }

            Spacer()
        }
        .task { await refreshNotificationStatus() }
    }

    /// The one card that is an offer rather than a requirement: agent status is
    /// opt-in, works on Claude Code only from here, and is fully reversible in
    /// Settings › Integrations (which also handles Codex).
    private var agentsPage: some View {
        VStack(alignment: .leading, spacing: OMSpacing.l) {
            Text("Your agents, at a glance")
                .font(OMFont.screenTitle)

            card {
                permissionRow(
                    icon: "bolt.horizontal.circle",
                    title: "Agent status (optional)",
                    description: OnboardingCopy.agentsDescription
                )

                HStack(spacing: OMSpacing.s) {
                    // `.conflict` carries whatever reason the installer found, which
                    // can be a whole sentence; the chip keeps one line and the tooltip
                    // holds the rest.
                    OMChip(text: agentHooksLabel, tint: agentHooksColor)
                        .lineLimit(1)
                        .help(agentHooksLabel)
                    Spacer()
                    Button(OnboardingCopy.hooksButton(agentHooks)) {
                        enableAgentHooks()
                    }
                    .glassButtonStyle()
                    .disabled(agentHooksInstalled)
                }

                if let agentHooksError {
                    Text(agentHooksError)
                        .font(OMFont.caption)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }

                Divider()
                Toggle(IntegrationsSettingsCopy.permissionsTitle, isOn: $answersPermissions)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(OMFont.caption)
            }

            Spacer()
        }
        .onAppear(perform: refreshAgentHooks)
    }

    /// The same picker as Settings › Pet (notch-island spec 2026-10-29 § 3.7).
    private var petPage: some View {
        VStack(alignment: .leading, spacing: OMSpacing.m) {
            Text(PetSettingsCopy.onboardingTitle)
                .font(OMFont.screenTitle)
            Text(PetSettingsCopy.onboardingCaption)
                .font(OMFont.caption)
                .foregroundStyle(.secondary)
            PetPickerView()
            Spacer()
        }
    }

    private var agentHooksInstalled: Bool {
        if case .installed = agentHooks { return true }
        return false
    }

    private var agentHooksLabel: String {
        switch agentHooks {
        case .installed: return "Hooks installed"
        case .outdated: return "Hooks installed — older than this build"
        case .notInstalled: return "Not enabled"
        case .conflict(let reason): return reason
        }
    }

    private var agentHooksColor: Color {
        switch agentHooks {
        case .installed: return .green
        case .outdated: return .orange
        case .notInstalled: return .secondary
        case .conflict: return .red
        }
    }

    private func refreshAgentHooks() {
        agentHooks = AgentHooksInstaller.claudeStatus(
            settingsURL: AgentPaths.claudeSettingsURL,
            helperPath: AgentPaths.helperSymlinkURL.path
        )
    }

    private func enableAgentHooks() {
        do {
            try AgentHooksInstaller.installClaude(
                settingsURL: AgentPaths.claudeSettingsURL,
                helperPath: AgentPaths.helperSymlinkURL.path
            )
            agentHooksError = nil
        } catch {
            agentHooksError = "Couldn't write ~/.claude/settings.json: \(error.localizedDescription)"
        }
        refreshAgentHooks()
    }

    private var notificationStatusColor: Color {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: return .green
        case .denied: return .red
        case .notDetermined: return .secondary
        @unknown default: return .secondary
        }
    }

    private var notificationStatusLabel: String {
        switch notificationStatus {
        case .authorized: return "Notifications: enabled"
        case .provisional: return "Notifications: provisional"
        case .ephemeral: return "Notifications: ephemeral"
        case .denied: return "Notifications: blocked"
        case .notDetermined: return "Notifications: not requested yet"
        @unknown default: return "Notifications: unknown state"
        }
    }

    private var notificationButtonLabel: String {
        switch notificationStatus {
        case .notDetermined: return "Request"
        case .denied: return "Open System Settings"
        case .authorized, .provisional, .ephemeral: return "Manage in System Settings"
        @unknown default: return "Open System Settings"
        }
    }

    private func handleNotificationButton() {
        switch notificationStatus {
        case .notDetermined:
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                Task { @MainActor in await refreshNotificationStatus() }
            }
        default:
            openSystemNotificationSettings()
        }
    }

    private func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        await MainActor.run { notificationStatus = settings.authorizationStatus }
    }

    private func openSystemNotificationSettings() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.usagetracker.app"
        let urls = [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)",
            "x-apple.systempreferences:com.apple.preference.notifications?id=\(bundleID)",
            "x-apple.systempreferences:com.apple.preference.notifications",
        ]
        for raw in urls {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    /// The chip's answer for a silent read of Claude Code's item: granted only when it was read.
    nonisolated static func keychainGranted(_ read: ClaudeSourceRead) -> Bool {
        if case .found = read { return true }
        return false
    }

    /// The keychain card's words: what is read, what to click, and where the button lives later.
    nonisolated static let keychainDescription = "We read the sign-in Claude Code stored in your macOS Keychain. Click **Grant access** and macOS will ask you to allow it — choose **Always Allow**. Brioche then reads it without that dialog and keeps it in memory only; \(SettingsPath.path(.advanced, "**\(AdvancedSettingsCopy.keychainTitle)**")) brings the dialog back if it's ever needed again."

    private func requestKeychainAccess() {
        do {
            try ClaudeOAuthProvider.forceKeychainRead()
            keychainGranted = true
            keychainError = nil
            AppState.shared.refreshNow()
        } catch {
            keychainGranted = false
            keychainError = error.localizedDescription
        }
    }

    /// One onboarding block on the same quiet tile the rest of the app uses for
    /// content. Glass is for controls; a card that holds text is not one.
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: OMSpacing.s) { content() }
            .padding(OMSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: OMRadius.tile, style: .continuous)
                    .fill(OMSurface.tile)
            )
    }

    private func permissionRow(icon: String, title: String, description: String) -> some View {
        HStack(alignment: .top, spacing: OMSpacing.m) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(.tint)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(OMFont.title)
                Text(.init(description))
                    .font(OMFont.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var readyPage: some View {
        VStack(spacing: OMSpacing.l) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.green)
            Text("You're all set!")
                .font(OMFont.screenTitle)
            card {
                tip("Click", OnboardingCopy.openTip(islandDisplayAttached: presence.islandDisplayAttached))
                tip("From the island", "open Dashboard or Settings; ⌘R refreshes")
                tip("Updates", "install themselves — signed and notarized")
                Divider()
                launchAtLoginRow
            }
            Spacer()
        }
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
    }

    private var launchAtLoginRow: some View {
        VStack(alignment: .leading, spacing: OMSpacing.s) {
            Toggle(GeneralSettingsCopy.launchAtLoginTitle, isOn: launchAtLoginSwitch)
                .toggleStyle(.switch)
                .controlSize(.small)
            if !hasStarted,
               let note = OnboardingCopy.temporaryCopyNote(isTemporaryCopy: Self.isTemporaryCopy, isOn: launchAtLogin) {
                Text(note)
                    .font(OMFont.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // What Settings › General would say of it, by the same rules.
            if hasStarted, let line = LoginItemRules.note(loginItem.status) ?? loginItem.error {
                HStack(spacing: OMSpacing.s) {
                    Text(line)
                        .font(OMFont.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if LoginItemRules.note(loginItem.status) != nil {
                        Button(LoginItemCopy.openButton, action: loginItem.openSystemSettings)
                            .glassButtonStyle()
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private func tip(_ label: String, _ description: String) -> some View {
        HStack(spacing: OMSpacing.s) {
            Text(label)
                .font(OMFont.caption.weight(.semibold))
                .padding(.horizontal, OMSpacing.s).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.18)))
                .frame(minWidth: 90, alignment: .leading)
            Text(description).font(OMFont.body).foregroundStyle(.secondary)
            Spacer()
        }
    }
}

#if DEBUG
#Preview("Tour — welcome") { OnboardingView(onFinish: {}) }
#Preview("Tour — welcome, dark") { OnboardingView(onFinish: {}).preferredColorScheme(.dark) }
#Preview("Tour — permissions") { OnboardingView(page: 1, onFinish: {}) }
#Preview("Tour — permissions, dark") { OnboardingView(page: 1, onFinish: {}).preferredColorScheme(.dark) }
#Preview("Tour — agents") { OnboardingView(page: 2, onFinish: {}) }
#Preview("Tour — agents, dark") { OnboardingView(page: 2, onFinish: {}).preferredColorScheme(.dark) }
#Preview("Tour — pet") { OnboardingView(page: 3, onFinish: {}) }
#Preview("Tour — ready") { OnboardingView(page: 4, onFinish: {}) }
#Preview("Tour — ready, dark") { OnboardingView(page: 4, onFinish: {}).preferredColorScheme(.dark) }
#endif
