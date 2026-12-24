import Foundation

/// When the menu bar shows a percentage next to the bar.
enum MenuBarNumberMode: String, CaseIterable, Identifiable, Sendable {
    /// Only when a single provider is on show — several numbers turn the menu bar into a ruler.
    case auto
    case always
    case never

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Only for a single provider"
        case .always: return "Always"
        case .never: return "Never"
        }
    }
}
import SwiftUI

enum RefreshInterval: Int, CaseIterable, Identifiable {
    case s30 = 30
    case m1 = 60
    case m5 = 300

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .s30: return "30 seconds"
        case .m1: return "1 minute"
        case .m5: return "5 minutes"
        }
    }
}

/// Which providers are switched on (Settings › Providers), read together: the one value both
/// lists in `AppState` are made from, so a provider added here reaches both.
struct ProviderSwitches: Equatable, Sendable {
    var claude: Bool
    var codex: Bool
    var antigravity: Bool
    var grok: Bool
    var mistral: Bool
}

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    /// The one place every default lives. Both the `@AppStorage` wrappers below and
    /// `resetToDefaults()` read from here — a second hardcoded copy is exactly what
    /// drifts apart the moment a setting is added.
    enum Defaults {
        static let refreshIntervalSeconds = 60
        static let anthropicBetaHeader = "oauth-2025-04-20"
        static let preferAdminWhenAvailable = false
        static let claudeWeeklyBudgetUSD: Double = 0
        static let notificationsEnabled = true
        static let threshold80 = 80
        static let threshold95 = 95
        static let providerProblemsEnabled = true
        static let paceAlertsEnabled = true
        static let paceAlertLeadMinutes = 45
        static let resetAlertsEnabled = true
        /// Off until asked for: nothing is wrong with a week that was not used up.
        static let unusedWeekAlertsEnabled = false
        static let quietHoursEnabled = true
        static let quietHoursStart = 23   // 23:00
        static let quietHoursEnd = 9      // 09:00
        static let dailySummaryEnabled = true
        static let dailySummaryHour = 9   // 09:00 local
        static let lastDailySummaryDay = ""
        static let menuBarHiddenServicesRaw = ""
        static let menuBarNumberMode = MenuBarNumberMode.auto
        static let showsRemaining = false
        static let hasSeenOnboarding = false
        static let launchAtLoginOffered = false
        static let hasOpenedIslandAfterUpdate = false
        static let agentsNotifyNeedsYou = true
        static let agentsNeedsYouBypassQuietHours = true
        static let agentsNotifyDone = false
        static let agentsShowInMenuBar = true
        static let agentsAnswerPermissions = true
        static let agentsHooksPromptDismissed = false
        static let agentsHooksPromptNotified = false
        /// Keep awake ends by itself on battery below 25 % (spec 2026-10-26, Battery floor).
        static let keepAwakeFloorEnabled = true
        /// Keep awake ends by itself when the Mac overheats with the lid closed (spec
        /// 2026-11-19, thermal guard, § Settings): off until the user turns it on, since the
        /// guard ships without its hand checks (amended 2026-11-22).
        static let keepAwakeThermalGuardEnabled = false
        /// The last duration Apply used, in minutes; one hour until the first Apply.
        static let keepAwakeDurationMinutes = 60
        /// Show in menu bar: nothing stored, so the default follows the displays
        /// (notch-island spec 2026-10-29 § 3.7, `StatusItemVisibilityRules`).
        static let showInMenuBar: Bool? = nil
        /// Island on displays without a notch (spec 2026-11-03 § P4): on, 4.1's virtual notch.
        static let virtualNotchEnabled = true
        /// Settings › Pet (notch-island spec 2026-10-29 § 3.7): on, on, the cat in ginger.
        static let petEnabled = true
        static let earsEnabled = true
        static let petChoice = PetChoice.standard
        /// The agents' CPU scale (spec 2026-11-19 agent resources, Decision 2): per core, as
        /// Activity Monitor counts.
        static let agentsCPUScale = AgentCPUScale.perCore
        /// The keys of features 4.5 § F7: what works from any app is off until asked for.
        static let answerHotkeysEnabled = false
        static let islandHotkeyEnabled = false

        // Provider toggles are auto-detection, not fixed values: a reset should
        // re-detect what's installed now rather than pin what was found at first
        // launch. `@AppStorage` keeps re-evaluating these until the user decides.
        static var claudeProviderEnabled: Bool { ClaudeOAuthProvider.isClaudeInstalled }
        static var codexProviderEnabled: Bool { CodexProvider.isCodexInstalled }
        static var antigravityProviderEnabled: Bool { AntigravityProvider.isAntigravityInstalled }
        static var grokProviderEnabled: Bool { GrokProvider.isGrokInstalled }
        static var mistralProviderEnabled: Bool { MistralProvider.isVibeInstalled }
    }

    @AppStorage("refreshIntervalSeconds", store: AppDefaults.store) var refreshIntervalSeconds: Int = Defaults.refreshIntervalSeconds
    // No `autoLaunch` key: launch at login is `SMAppService` state, and the Settings
    // toggle has always read and written it (`LoginItemModel`). The stored
    // preference was written by nothing and read by nothing but its own reset.
    @AppStorage("anthropicBetaHeader", store: AppDefaults.store) var anthropicBetaHeader: String = Defaults.anthropicBetaHeader
    @AppStorage("preferAdminWhenAvailable", store: AppDefaults.store) var preferAdminWhenAvailable: Bool = Defaults.preferAdminWhenAvailable
    // Defaults to on wherever Claude has been seen on this Mac: ~/.claude, the Claude app,
    // or a kept Claude reading (spec 2026-10-25 § Package 1).
    @AppStorage("claudeProviderEnabled", store: AppDefaults.store) var claudeProviderEnabled: Bool = Defaults.claudeProviderEnabled
    // Defaults to on when the Codex CLI has been signed into on this machine.
    @AppStorage("codexProviderEnabled", store: AppDefaults.store) var codexProviderEnabled: Bool = Defaults.codexProviderEnabled
    // Defaults to on when Antigravity (app or CLI) is installed on this machine.
    @AppStorage("antigravityProviderEnabled", store: AppDefaults.store) var antigravityProviderEnabled: Bool = Defaults.antigravityProviderEnabled
    // Defaults to on once the Grok CLI has been signed into on this machine.
    @AppStorage("grokProviderEnabled", store: AppDefaults.store) var grokProviderEnabled: Bool = Defaults.grokProviderEnabled
    // Defaults to on where vibe has a home, ~/.vibe (spec 2026-11-10 Mistral provider § States).
    @AppStorage("mistralProviderEnabled", store: AppDefaults.store) var mistralProviderEnabled: Bool = Defaults.mistralProviderEnabled
    /// The five switches above as they stand this moment.
    var providerSwitches: ProviderSwitches {
        ProviderSwitches(
            claude: claudeProviderEnabled,
            codex: codexProviderEnabled,
            antigravity: antigravityProviderEnabled,
            grok: grokProviderEnabled,
            mistral: mistralProviderEnabled
        )
    }
    // Pay-as-you-go accounts: weekly $ budget the local CLI spend is measured
    // against (0 = no budget set). Only used when the account has no rate windows.
    @AppStorage("claudeWeeklyBudgetUSD", store: AppDefaults.store) var claudeWeeklyBudgetUSD: Double = Defaults.claudeWeeklyBudgetUSD
    @AppStorage("notificationsEnabled", store: AppDefaults.store) var notificationsEnabled: Bool = Defaults.notificationsEnabled
    @AppStorage("threshold80", store: AppDefaults.store) var threshold80: Int = Defaults.threshold80
    @AppStorage("threshold95", store: AppDefaults.store) var threshold95: Int = Defaults.threshold95
    /// The first warning in force, always below the final one (`WarningThresholds`).
    var firstWarning: Int { WarningThresholds.first(stored: threshold80, final: threshold95) }

    /// The final warning in force, always inside its bounds.
    var finalWarning: Int { WarningThresholds.final(stored: threshold95) }

    /// Puts right a pair 4.4.0 stored crossed and a number stored outside its bounds, once, as the
    /// store is made: left as stored, the first warning would jump back up when the final one is raised.
    func healWarnings() {
        let first = firstWarning, final = finalWarning
        if threshold80 != first { threshold80 = first }
        if threshold95 != final { threshold95 = final }
    }

    /// Where "near the limit" starts everywhere (spec 2026-12-23 UX pass § U2, O31): the final
    /// warning, in used percent.
    var finalWarningPercent: Double { Double(finalWarning) }
    /// One notification when a provider's sign-in expires or it cannot be read (`ProviderWatch`).
    @AppStorage("providerProblemsEnabled", store: AppDefaults.store) var providerProblemsEnabled: Bool = Defaults.providerProblemsEnabled
    /// "At this pace you'll run out before the window resets": a session window by its last half
    /// hour, a weekly one by its average (`LimitAlertRules`).
    @AppStorage("paceAlertsEnabled", store: AppDefaults.store) var paceAlertsEnabled: Bool = Defaults.paceAlertsEnabled
    /// How far ahead the pace alert warns, in minutes.
    @AppStorage("paceAlertLeadMinutes", store: AppDefaults.store) var paceAlertLeadMinutes: Int = Defaults.paceAlertLeadMinutes
    /// "The window you're squeezed against resets in a few minutes", and "the limit you ran out of
    /// is back" (`LimitAlertRules`).
    @AppStorage("resetAlertsEnabled", store: AppDefaults.store) var resetAlertsEnabled: Bool = Defaults.resetAlertsEnabled
    /// "This week resets tomorrow, mostly unused" (`LimitAlertRules.endsMostlyUnused`).
    @AppStorage("unusedWeekAlertsEnabled", store: AppDefaults.store) var unusedWeekAlertsEnabled: Bool = Defaults.unusedWeekAlertsEnabled
    @AppStorage("quietHoursEnabled", store: AppDefaults.store) var quietHoursEnabled: Bool = Defaults.quietHoursEnabled
    @AppStorage("quietHoursStart", store: AppDefaults.store) var quietHoursStart: Int = Defaults.quietHoursStart
    @AppStorage("quietHoursEnd", store: AppDefaults.store) var quietHoursEnd: Int = Defaults.quietHoursEnd
    @AppStorage("dailySummaryEnabled", store: AppDefaults.store) var dailySummaryEnabled: Bool = Defaults.dailySummaryEnabled
    @AppStorage("dailySummaryHour", store: AppDefaults.store) var dailySummaryHour: Int = Defaults.dailySummaryHour
    /// The daily summary's hour in force, always one of the day's (`UsageNotifier.summaryHour`).
    var summaryHour: Int { UsageNotifier.summaryHour(stored: dailySummaryHour) }

    /// Puts right an hour stored outside the day, as `healWarnings` does the warnings.
    func healSummaryHour() {
        let hour = summaryHour
        if dailySummaryHour != hour { dailySummaryHour = hour }
    }
    @AppStorage("lastDailySummaryDay", store: AppDefaults.store) var lastDailySummaryDay: String = Defaults.lastDailySummaryDay
    /// Service ids kept out of the menu bar, comma-separated. They stay in the popover,
    /// the widget and notifications — this is purely about menu bar real estate.
    @AppStorage("menuBarHiddenServices", store: AppDefaults.store) var menuBarHiddenServicesRaw: String = Defaults.menuBarHiddenServicesRaw
    @AppStorage("menuBarNumberMode", store: AppDefaults.store) var menuBarNumberMode: MenuBarNumberMode = Defaults.menuBarNumberMode

    /// Defaults key for the display mode. Spelled out because it is read by name in
    /// the tests, and because the property below is not `@AppStorage`.
    static let showsRemainingKey = "showsRemaining"

    /// "Show remaining instead of used": every ring, bar and number counts down from
    /// 100 instead of up from 0.
    ///
    /// Deliberately not `@AppStorage` like its neighbours. `@AppStorage` is a
    /// `DynamicProperty`: inside an `ObservableObject` it reads and writes
    /// `UserDefaults` correctly but never sends `objectWillChange`, so nothing that
    /// observes this store is invalidated when it moves. Every other preference here
    /// can live with that — they gate a poll, a notification or a pill that redraws
    /// on the next snapshot. This one has to repaint every ring in the app the
    /// instant the switch moves, so it is a plain `@Published` over an explicit
    /// read and write of the same key.
    @Published var showsRemaining: Bool = Defaults.showsRemaining {
        didSet {
            guard oldValue != showsRemaining else { return }
            AppDefaults.store.set(showsRemaining, forKey: Self.showsRemainingKey)
        }
    }

    /// What every surface asks for. One computed property rather than each view
    /// spelling out the ternary, so "off means used" is decided once.
    var percentMode: PercentDisplay.Mode { showsRemaining ? .remaining : .used }

    /// The tour was finished or closed. Set by `markTourSeen`, cleared by `forgetTourSeen` alone.
    nonisolated static let hasSeenOnboardingKey = "hasSeenOnboarding"
    @AppStorage(SettingsStore.hasSeenOnboardingKey, store: AppDefaults.store) var hasSeenOnboarding: Bool = Defaults.hasSeenOnboarding

    /// The tour has offered Launch at login once (spec 2026-12-23 UX pass § U3, O14). Nothing
    /// clears it: the reset's dialog says the login item stays as it is, so the tour after a
    /// reset must not switch it on.
    nonisolated static let launchAtLoginOfferedKey = "launchAtLoginOffered"
    @AppStorage(SettingsStore.launchAtLoginOfferedKey, store: AppDefaults.store) var launchAtLoginOffered: Bool = Defaults.launchAtLoginOffered

    /// The tour's end, by any way out (`OnboardingWindowController`).
    func markTourSeen() {
        hasSeenOnboarding = true
        launchAtLoginOffered = true
    }

    /// Brings the tour back, for Replay and for Reset all settings. A tour seen before the offer
    /// had a mark (4.4.0) counts as offered, so the tour that comes back shows the login item as
    /// it is. Asks the defaults themselves: an `@AppStorage` here does not see a write made elsewhere.
    func forgetTourSeen() {
        if AppDefaults.store.bool(forKey: Self.hasSeenOnboardingKey) {
            launchAtLoginOffered = true
        }
        hasSeenOnboarding = Defaults.hasSeenOnboarding
    }

    /// The one time a launch opened the island in place of a status item that went away with
    /// 4.0, or found it had no need to (`StatusItemVisibilityRules.firstLaunchAfterUpdate`).
    @AppStorage("hasOpenedIslandAfterUpdate", store: AppDefaults.store) var hasOpenedIslandAfterUpdate: Bool = Defaults.hasOpenedIslandAfterUpdate

    /// The newest version whose What's new was shown, or had nothing to show (features 4.5 § F9);
    /// nil on a fresh install and after 4.4 or earlier. Not a setting: no reset puts it back.
    /// `WhatsNewRules.mark` says what to write.
    nonisolated static let whatsNewSeenVersionKey = WhatsNewRules.markKey(isDebugBuild: Updater.isDebugBuild)
    var whatsNewSeenVersion: String? {
        get { AppDefaults.store.string(forKey: Self.whatsNewSeenVersionKey) }
        set { AppDefaults.store.set(newValue, forKey: Self.whatsNewSeenVersionKey) }
    }

    /// A session stopped and is waiting for a permission decision.
    @AppStorage("agentsNotifyNeedsYou", store: AppDefaults.store) var agentsNotifyNeedsYou: Bool = Defaults.agentsNotifyNeedsYou
    /// "Needs you" is the one alert worth waking someone: on by default it ignores
    /// quiet hours, because an agent that waits all night has wasted the night.
    @AppStorage("agentsNeedsYouBypassQuietHours", store: AppDefaults.store) var agentsNeedsYouBypassQuietHours: Bool = Defaults.agentsNeedsYouBypassQuietHours
    /// A session finished its turn. Off by default — it fires on every reply.
    @AppStorage("agentsNotifyDone", store: AppDefaults.store) var agentsNotifyDone: Bool = Defaults.agentsNotifyDone
    /// The agents pill in the menu bar (count of live sessions).
    @AppStorage("agentsShowInMenuBar", store: AppDefaults.store) var agentsShowInMenuBar: Bool = Defaults.agentsShowInMenuBar
    /// Phase 4: hold a Claude Code permission request and offer Allow / Deny from
    /// Omelette while the hosting terminal is not in front. Read by `PermissionBroker`.
    nonisolated static let agentsAnswerPermissionsKey = "agentsAnswerPermissions"
    @AppStorage(SettingsStore.agentsAnswerPermissionsKey, store: AppDefaults.store) var agentsAnswerPermissions: Bool = Defaults.agentsAnswerPermissions
    /// "Not now" on the one-time hooks prompt. Hooks stay opt-in, so the answer
    /// is remembered and the row never asks again — a settings reset is the way back.
    @AppStorage("agentsHooksPromptDismissed", store: AppDefaults.store) var agentsHooksPromptDismissed: Bool = Defaults.agentsHooksPromptDismissed
    /// The launch notification for that prompt has been delivered. One per install,
    /// ever — separate from the row, which the popover can show until it is answered.
    @AppStorage("agentsHooksPromptNotified", store: AppDefaults.store) var agentsHooksPromptNotified: Bool = Defaults.agentsHooksPromptNotified
    /// Read at every Apply, and sent to an armed helper the moment it changes
    /// (`KeepAwakeModel.floorChanged`).
    @AppStorage("keepAwakeFloorEnabled", store: AppDefaults.store) var keepAwakeFloorEnabled: Bool = Defaults.keepAwakeFloorEnabled
    /// Sent to an armed helper that knows the guard the moment it changes, and again whenever
    /// one of its replies says otherwise (`KeepAwakeModel.thermalGuardChanged`,
    /// `reconcileThermalGuard`).
    @AppStorage("keepAwakeThermalGuardEnabled", store: AppDefaults.store) var keepAwakeThermalGuardEnabled: Bool = Defaults.keepAwakeThermalGuardEnabled
    /// The guard's key, spelled out for the keep-awake card's own `@AppStorage` (it redraws when
    /// the switch moves) and for the tests.
    nonisolated static let keepAwakeThermalGuardKey = "keepAwakeThermalGuardEnabled"
    /// The last duration Apply used, in minutes; the popover's fields start from
    /// `KeepAwakeRules.parts(totalMinutes:)` of it.
    @AppStorage("keepAwakeDurationMinutes", store: AppDefaults.store) var keepAwakeDurationMinutes: Int = Defaults.keepAwakeDurationMinutes

    /// Defaults key for Show in menu bar. Spelled out because the tests read it by name.
    static let showInMenuBarKey = "showInMenuBar"

    /// Show in menu bar (notch-island spec 2026-10-29 § 3.7, D4; spec 2026-11-03 § Status
    /// item): nil until the user flips the switch, so the default can follow the displays —
    /// off while a display shows the island (a notch, or the pill on a display without one). A plain `@Published` over an explicit read and write of the key, for the
    /// reason `showsRemaining` gives: the status item hides and shows the moment it moves.
    @Published var showInMenuBar: Bool? = Defaults.showInMenuBar {
        didSet {
            guard oldValue != showInMenuBar else { return }
            if let showInMenuBar {
                AppDefaults.store.set(showInMenuBar, forKey: Self.showInMenuBarKey)
            } else {
                AppDefaults.store.removeObject(forKey: Self.showInMenuBarKey)
            }
        }
    }

    /// Defaults key for Island on displays without a notch. Spelled out because the tests read it by name.
    static let virtualNotchEnabledKey = "virtualNotchEnabled"

    /// Island on displays without a notch (spec 2026-11-03 § P4): on, a display without a camera
    /// housing gets the virtual notch; off, 4.0's menu bar icon and its panel there. Every reading of
    /// the displays carries it (`IslandScreen.current()`). A plain `@Published` over an explicit key for
    /// the reason `showsRemaining` gives: the pills, the ears and the status item follow at once.
    @Published var virtualNotchEnabled: Bool = Defaults.virtualNotchEnabled {
        didSet {
            guard oldValue != virtualNotchEnabled else { return }
            AppDefaults.store.set(virtualNotchEnabled, forKey: Self.virtualNotchEnabledKey)
        }
    }

    /// Defaults keys for Settings › Pet. Spelled out because the tests read them by name.
    static let petEnabledKey = "petEnabled"
    static let earsEnabledKey = "earsEnabled"
    static let petAnimalKey = "petAnimal"
    static let petPaletteKey = "petPalette"

    /// The pet on the island (§ 3.7, D12). A plain `@Published` over an explicit key for the reason
    /// `showsRemaining` gives: the island's layout and the ears follow at once.
    @Published var petEnabled: Bool = Defaults.petEnabled {
        didSet {
            guard oldValue != petEnabled else { return }
            AppDefaults.store.set(petEnabled, forKey: Self.petEnabledKey)
        }
    }

    /// The ears beside the notch (§ 3.6, § 3.7).
    @Published var earsEnabled: Bool = Defaults.earsEnabled {
        didSet {
            guard oldValue != earsEnabled else { return }
            AppDefaults.store.set(earsEnabled, forKey: Self.earsEnabledKey)
        }
    }

    /// The animal and palette as chosen, one value so a picker click is one change. It may be stale:
    /// everything that draws goes through `PetChoiceRules.resolved`.
    @Published var petChoice: PetChoice = Defaults.petChoice {
        didSet {
            guard oldValue != petChoice else { return }
            AppDefaults.store.set(petChoice.animal, forKey: Self.petAnimalKey)
            AppDefaults.store.set(petChoice.palette, forKey: Self.petPaletteKey)
        }
    }

    /// What the defaults hold as a choice: nothing is the standard pet; an animal with no palette
    /// is that animal, its palette resolved when it is drawn.
    nonisolated static func storedPetChoice(animal: String?, palette: String?) -> PetChoice {
        guard let animal else { return PetChoice.standard }
        return PetChoice(animal: animal, palette: palette ?? "")
    }

    /// Defaults key for the agents' CPU scale. Spelled out because the tests read it by name.
    static let agentsCPUScaleKey = "agentsCPUScale"

    /// What the island and the Agents tab print a session's CPU on (spec 2026-11-19 agent
    /// resources, Decision 2); `status.json` stays per core. A plain `@Published` over an
    /// explicit key for the reason `showsRemaining` gives: both repaint the moment it moves.
    @Published var agentsCPUScale: AgentCPUScale = Defaults.agentsCPUScale {
        didSet {
            guard oldValue != agentsCPUScale else { return }
            AppDefaults.store.set(agentsCPUScale.rawValue, forKey: Self.agentsCPUScaleKey)
        }
    }

    /// What the defaults hold as a scale: Whole Mac only when they hold its raw value.
    nonisolated static func storedCPUScale(_ raw: String?) -> AgentCPUScale {
        raw.flatMap(AgentCPUScale.init(rawValue:)) ?? .perCore
    }

    /// Defaults keys for the two keyboard switches. Spelled out because the tests read them by name.
    static let answerHotkeysEnabledKey = "answerHotkeysEnabled"
    static let islandHotkeyEnabledKey = "islandHotkeyEnabled"

    /// ⌃⌥⌘↩ and ⌃⌥⌘⌫ answer the one request that waits (features 4.5 § F7). A plain `@Published` over
    /// an explicit key for the reason `showsRemaining` gives: `HotkeyController` follows at once.
    @Published var answerHotkeysEnabled: Bool = Defaults.answerHotkeysEnabled {
        didSet {
            guard oldValue != answerHotkeysEnabled else { return }
            AppDefaults.store.set(answerHotkeysEnabled, forKey: Self.answerHotkeysEnabledKey)
        }
    }

    /// ⌃⌥⌘Space opens and closes the island (features 4.5 § F7).
    @Published var islandHotkeyEnabled: Bool = Defaults.islandHotkeyEnabled {
        didSet {
            guard oldValue != islandHotkeyEnabled else { return }
            AppDefaults.store.set(islandHotkeyEnabled, forKey: Self.islandHotkeyEnabledKey)
        }
    }

    /// Puts back every setting in the table its dialog reads (`SettingsResetCategory.items`). A
    /// setting added above belongs there; `SettingsStoreTests` fails until it is.
    ///
    /// Launch at login is not here and no caller adds it (spec 2026-12-23 UX pass, O15): it is OS
    /// state (`SMAppService`, `LoginItemModel`), not a preference, and a reset that took Brioche
    /// out of Login Items said nothing about it.
    func resetToDefaults() {
        for category in SettingsResetCategory.allCases {
            for item in category.items { item.reset(self) }
        }
    }

    /// Settings › Advanced › Reset keep awake puts these three back, and nothing else.
    func resetKeepAwake() {
        for item in SettingsResetCategory.keepAwake.items { item.reset(self) }
    }

    /// The tab the 3.x popover (and 4.0 before its navigation) remembered. The island keeps no
    /// page between opens (notch-island spec § 3.4), so nothing reads or writes it now; Reset
    /// still removes the copy an older build left.
    static let popoverTabKey = "selectedProviderTab"

    var menuBarHiddenServices: Set<String> {
        get { Set(menuBarHiddenServicesRaw.split(separator: ",").map(String.init)) }
        set { menuBarHiddenServicesRaw = newValue.sorted().joined(separator: ",") }
    }

    func isShownInMenuBar(_ serviceID: String) -> Bool {
        !menuBarHiddenServices.contains(serviceID)
    }

    func setShownInMenuBar(_ serviceID: String, _ shown: Bool) {
        var hidden = menuBarHiddenServices
        if shown { hidden.remove(serviceID) } else { hidden.insert(serviceID) }
        menuBarHiddenServices = hidden
    }

    private init() {
        // Property observers do not fire from an initializer, which is exactly what
        // is wanted here: reading the stored value must not write it back.
        showsRemaining = AppDefaults.store.bool(forKey: Self.showsRemainingKey)
        showInMenuBar = AppDefaults.store.object(forKey: Self.showInMenuBarKey) as? Bool
        virtualNotchEnabled = AppDefaults.store.object(forKey: Self.virtualNotchEnabledKey) as? Bool
            ?? Defaults.virtualNotchEnabled
        petEnabled = AppDefaults.store.object(forKey: Self.petEnabledKey) as? Bool ?? Defaults.petEnabled
        earsEnabled = AppDefaults.store.object(forKey: Self.earsEnabledKey) as? Bool ?? Defaults.earsEnabled
        petChoice = Self.storedPetChoice(
            animal: AppDefaults.store.string(forKey: Self.petAnimalKey),
            palette: AppDefaults.store.string(forKey: Self.petPaletteKey)
        )
        agentsCPUScale = Self.storedCPUScale(AppDefaults.store.string(forKey: Self.agentsCPUScaleKey))
        answerHotkeysEnabled = AppDefaults.store.bool(forKey: Self.answerHotkeysEnabledKey)
        islandHotkeyEnabled = AppDefaults.store.bool(forKey: Self.islandHotkeyEnabledKey)
        healWarnings()
        healSummaryHour()
    }

    var interval: TimeInterval {
        TimeInterval(refreshIntervalSeconds)
    }
}
