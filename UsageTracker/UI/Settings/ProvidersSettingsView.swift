import SwiftUI

/// Settings › Providers' words and rules (`Settings-Providers(-Light).dc.html`): one row
/// per provider with its logo, where its numbers come from, its state as a dot and a
/// line, its switch, and "Forget last known" on a provider that is showing kept numbers.
enum ProvidersSettingsCopy {
    struct Provider: Equatable, Sendable, Identifiable {
        let id: String
        let name: String
        /// Where its numbers come from. nil for a provider the app knows only from a poll.
        let source: String?
        /// The SF Symbol when the logo asset is missing.
        let sfFallback: String
        /// The Admin API organisation is polled while its key is set: no switch.
        let hasSwitch: Bool
    }

    static let claudeID = "claude"
    static let codexID = "codex"
    static let antigravityID = "antigravity"
    static let grokID = "grok"
    static let mistralID = "mistral"
    static let adminID = "anthropic-admin"

    /// The mockup's four rows in its order, then Mistral (spec 2026-11-10 § Surfaces).
    static let listed: [Provider] = [
        Provider(id: claudeID, name: "Claude", source: "Claude Code sign-in", sfFallback: "sparkles", hasSwitch: true),
        Provider(id: codexID, name: "Codex", source: "Local Codex CLI, needs codex login", sfFallback: "terminal", hasSwitch: true),
        Provider(id: antigravityID, name: "Antigravity", source: "agy CLI; app or IDE before 2.34", sfFallback: "circle.hexagongrid", hasSwitch: true),
        Provider(id: grokID, name: "Grok", source: "Local Grok CLI, grok.com fallback", sfFallback: "bolt", hasSwitch: true),
        Provider(id: mistralID, name: "Mistral", source: "API key from the vibe CLI", sfFallback: "cat", hasSwitch: true),
    ]

    static let adminSource = "Admin API key, in Advanced"
    static let forgetLink = "Forget last known"
    static let forgetHelp = "Clears the stored reading for that provider. The dimmed \"last known\" numbers disappear straight away and come back only when it reports again."

    // Row metrics (`Settings-Providers.dc.html`).
    static let logoBox: CGFloat = 28
    static let logoGlyph: CGFloat = 20
    static let nameSize: CGFloat = 13.5
    static let sourceSize: CGFloat = 12
    static let nameSpacing: CGFloat = 8
    static let lineSpacing: CGFloat = 3
    static let trailingSpacing: CGFloat = 14
    static let verticalPadding: CGFloat = 12

    /// The listed providers, then any other service the last poll returned (the
    /// Admin API organisation, which 2.x's Account tab listed too), without a switch.
    static func rows(services: [ServiceSnapshot]) -> [Provider] {
        let listedIDs = Set(listed.map(\.id))
        let others = services
            .filter { !listedIDs.contains($0.id) }
            .map { service in
                Provider(
                    id: service.id,
                    name: service.displayName,
                    source: service.id == adminID ? adminSource : nil,
                    sfFallback: service.icon,
                    hasSwitch: false
                )
            }
        return listed + others
    }

    /// VoiceOver's name for a provider's switch. Off means not polled at all, so "Show" said less
    /// than it does (Settings › Menu bar has the switch that shows).
    static func switchLabel(_ name: String) -> String {
        "Track \(name)"
    }

    static func logo(for provider: Provider, service: ServiceSnapshot?) -> SettingsLogo {
        SettingsLogo(
            serviceID: provider.id,
            sfFallback: service?.icon ?? provider.sfFallback,
            boxSize: logoBox,
            glyphSize: logoGlyph
        )
    }

    /// The row's state (spec § Settings: "status is a dot + text"): "Connected · Max 20x",
    /// "Not running · last known 12:50", "Off". A switched-off provider is off whatever
    /// it last said; one switched on and not yet polled is "Checking…".
    static func status(
        for service: ServiceSnapshot?,
        isEnabled: Bool,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> SettingsStatus {
        guard isEnabled else { return SettingsStatus(text: "Off", dot: .muted) }
        guard let service else { return SettingsStatus(text: "Checking…", dot: .muted) }
        let stamp = RetainedCopy.lastKnownStamp(for: service, now: now, calendar: calendar, locale: locale)
        switch service.state {
        case .ok:
            let plan = PopoverCopy.planLine(plan: service.plan, displayName: service.displayName)
            return SettingsStatus(text: ["Connected", plan].compactMap { $0 }.joined(separator: " · "), dot: .ok)
        case .notRunning:
            return SettingsStatus(text: withStamp("Not running", stamp), dot: .muted)
        case .unavailable:
            return SettingsStatus(text: withStamp("Needs agy", stamp), dot: .muted)
        case .notSignedIn:
            return SettingsStatus(text: withStamp("Sign in needed", stamp), dot: .warning)
        case .error:
            return SettingsStatus(text: withStamp("Error", stamp), dot: .critical)
        }
    }

    /// Only a provider showing kept numbers has anything visible to forget (spec: "'Forget
    /// last known' inline" on the retained row).
    static func showsForget(_ service: ServiceSnapshot?) -> Bool {
        service?.isRetained == true
    }

    /// What Claude's row offers beside its switch: the Sign in button while Claude is on and not
    /// signed in or expired, the install link when no Claude Code is on this Mac, the grant button
    /// while macOS keeps the sign-in from Brioche (spec 2026-12-23 UX pass § U3, O11). nil for every
    /// other row, for Claude off or reading fine, and for a sign-in that cannot be read.
    static func claudeAction(
        for provider: Provider, service: ServiceSnapshot?, isEnabled: Bool, binaryFound: Bool
    ) -> ClaudeRecovery? {
        guard provider.id == claudeID, isEnabled,
              let recovery = ClaudeSignInCopy.recovery(for: service, binaryFound: binaryFound),
              recovery != .noAction
        else { return nil }
        return recovery
    }

    /// The line under Claude's status after a click: what the sign-in or the keychain request left,
    /// amber when it failed. Only beside the button it came from.
    static func claudeNote(
        _ note: ClaudeSignInNote?, action: ClaudeRecovery?, keychain: ClaudeKeychainAccessModel.Phase = .idle
    ) -> SettingsCaption? {
        guard let action else { return nil }
        if action == .keychainAccess { return AdvancedSettingsCopy.keychainNote(keychain) }
        switch note {
        case nil: return nil
        case .pending?: return SettingsCaption(text: ClaudeSignInCopy.pendingLine, token: .secondary)
        case .failed(let detail)?: return SettingsCaption(text: ClaudeSignInCopy.launchFailure(detail), token: .warning)
        }
    }

    /// "Last fetch 7s ago"; "Nothing fetched yet" before the first reading.
    static func lastFetch(fetchedAt: Date, now: Date) -> String {
        guard fetchedAt.timeIntervalSince1970 >= 1 else { return "Nothing fetched yet" }
        return "Last fetch \(SettingsCopy.ago(from: fetchedAt, now: now))"
    }

    /// The caption under the list. Every listed provider has a switch, Claude's since spec
    /// 2026-10-25 § Package 1, and off means not polled at all.
    static func footer(fetchedAt: Date, now: Date) -> String {
        "\(lastFetch(fetchedAt: fetchedAt, now: now)). A provider switched off is not polled. A provider that is closed keeps its last known numbers, dimmed, until you forget them."
    }

    /// The last poll's error, 2.x Account's warning line, as an amber line under the list.
    static func lastErrorNote(_ error: String?) -> SettingsCaption? {
        guard let text = error?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return SettingsCaption(text: text, token: .warning)
    }

    private static func withStamp(_ state: String, _ stamp: String?) -> String {
        guard let stamp else { return state }
        return "\(state) · last known \(stamp)"
    }
}

/// Settings › Providers: 2.x Account › Connected services and General › Providers in one
/// list. The row's age is worked out when the page draws; `AppState` redraws it on every
/// poll, as 2.x's "Last fetch" row was (no timer: text built in a hidden window flips on
/// macOS 27).
struct ProvidersSettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var state = AppState.shared
    /// Claude's Sign in: whether a `claude` is on this Mac, and what the last click did.
    @ObservedObject private var claudeSignIn = ClaudeSignInModel.shared
    @ObservedObject private var keychainAccess = ClaudeKeychainAccessModel.shared

    var body: some View {
        let snapshot = state.snapshot
        let now = Date()
        SettingsPage(tab: .providers) {
            SettingsSection(
                footer: ProvidersSettingsCopy.footer(fetchedAt: snapshot.fetchedAt, now: now),
                note: ProvidersSettingsCopy.lastErrorNote(snapshot.lastError)
            ) {
                ForEach(ProvidersSettingsCopy.rows(services: snapshot.services)) { provider in
                    row(provider, service: snapshot.services.first { $0.id == provider.id }, now: now)
                }
            }
        }
        // A provider switched on or off is polled, or dropped, at once.
        .onChange(of: settings.claudeProviderEnabled) { _, _ in AppState.shared.refreshNow() }
        .onChange(of: settings.codexProviderEnabled) { _, _ in AppState.shared.refreshNow() }
        .onChange(of: settings.antigravityProviderEnabled) { _, _ in AppState.shared.refreshNow() }
        .onChange(of: settings.grokProviderEnabled) { _, _ in AppState.shared.refreshNow() }
        .onChange(of: settings.mistralProviderEnabled) { _, _ in AppState.shared.refreshNow() }
    }

    private func row(_ provider: ProvidersSettingsCopy.Provider, service: ServiceSnapshot?, now: Date) -> some View {
        let toggle = enabledBinding(for: provider)
        let status = ProvidersSettingsCopy.status(for: service, isEnabled: toggle?.wrappedValue ?? true, now: now)
        let claudeAction = ProvidersSettingsCopy.claudeAction(
            for: provider, service: service, isEnabled: toggle?.wrappedValue ?? true,
            binaryFound: claudeSignIn.binaryFound
        )
        return HStack(spacing: SettingsRowRules.spacing) {
            SettingsLogoView(logo: ProvidersSettingsCopy.logo(for: provider, service: service))
            VStack(alignment: .leading, spacing: ProvidersSettingsCopy.lineSpacing) {
                HStack(alignment: .firstTextBaseline, spacing: ProvidersSettingsCopy.nameSpacing) {
                    Text(provider.name)
                        .font(.system(size: ProvidersSettingsCopy.nameSize, weight: .semibold))
                        .foregroundStyle(.om(.text))
                    if let source = provider.source {
                        Text(source)
                            .font(.system(size: ProvidersSettingsCopy.sourceSize))
                            .foregroundStyle(.om(.secondary))
                            .lineLimit(1)
                    }
                }
                SettingsStatusLabel(status: status)
                if let note = ProvidersSettingsCopy.claudeNote(
                    claudeSignIn.note, action: claudeAction, keychain: keychainAccess.phase
                ) {
                    SettingsCaptionText(caption: note)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: ProvidersSettingsCopy.trailingSpacing) {
                if ProvidersSettingsCopy.showsForget(service) {
                    Button(ProvidersSettingsCopy.forgetLink) {
                        state.forgetLastKnown(serviceID: provider.id)
                    }
                    .buttonStyle(.omLink)
                    .help(ProvidersSettingsCopy.forgetHelp)
                }
                if claudeAction == .signIn {
                    Button(ClaudeSignInCopy.signInButton) {
                        Task { await ClaudeSignInModel.shared.signIn() }
                    }
                    .buttonStyle(.settings)
                } else if claudeAction == .install {
                    Link(ClaudeSignInCopy.installLinkTitle, destination: ClaudeSignInCopy.installURL)
                        .font(.system(size: ProvidersSettingsCopy.sourceSize))
                } else if claudeAction == .keychainAccess {
                    if keychainAccess.isAsking {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(AdvancedSettingsCopy.keychainAsking)
                    }
                    Button(ClaudeSignInCopy.grantButton) {
                        Task { await keychainAccess.requestAccess() }
                    }
                    .buttonStyle(.settings)
                    .disabled(keychainAccess.isAsking)
                }
                if let toggle {
                    SettingsSwitch(label: ProvidersSettingsCopy.switchLabel(provider.name), isOn: toggle)
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, SettingsRowRules.horizontalPadding)
        .padding(.vertical, ProvidersSettingsCopy.verticalPadding)
    }

    /// The provider's switch. nil for a provider without one (the Admin API organisation).
    private func enabledBinding(for provider: ProvidersSettingsCopy.Provider) -> Binding<Bool>? {
        guard provider.hasSwitch else { return nil }
        switch provider.id {
        case ProvidersSettingsCopy.claudeID: return $settings.claudeProviderEnabled
        case ProvidersSettingsCopy.codexID: return $settings.codexProviderEnabled
        case ProvidersSettingsCopy.antigravityID: return $settings.antigravityProviderEnabled
        case ProvidersSettingsCopy.grokID: return $settings.grokProviderEnabled
        case ProvidersSettingsCopy.mistralID: return $settings.mistralProviderEnabled
        default: return nil
        }
    }
}
