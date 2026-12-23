import Foundation

/// What Reset all settings puts back, as its dialog names it (spec 2026-12-23 UX pass § U3, O15).
/// A setting added to `SettingsStore` belongs to one of these, or adds one.
enum SettingsResetCategory: String, CaseIterable, Sendable {
    case providers = "which providers are tracked"
    case refresh = "the refresh interval"
    case menuBar = "the menu bar"
    case figures = "how percentages and CPU are shown"
    case island = "the island on displays without a notch"
    case pet = "the pet and the ears"
    case alerts = "every alert with its thresholds and quiet hours"
    case permissions = "answering permission requests"
    case keyboard = "the keyboard shortcuts"
    case keepAwake = "keep awake's switches and last duration"
    case api = "the weekly budget with the Admin API preference and the beta flag"
    case dashboard = "the Dashboard's provider with the Limits tab's window and grouping"
    case tour = "the welcome tour and the offer to install the hooks"
}

/// One stored value the reset puts back, and the key it is stored under.
@MainActor
struct SettingsResetItem {
    let key: String
    let reset: @MainActor (SettingsStore) -> Void

    init(_ key: String, _ reset: @escaping @MainActor (SettingsStore) -> Void) {
        self.key = key
        self.reset = reset
    }

    /// A `@Published` value over a key of its own. Its `didSet` skips an unchanged value, and the
    /// key can hold what the object never saw (a restored domain, another copy of the app), so it
    /// is removed either way.
    static func published(_ key: String, _ reset: @escaping @MainActor (SettingsStore) -> Void) -> SettingsResetItem {
        SettingsResetItem(key) {
            reset($0)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// A choice kept in a view, or left by an older build: the key is all there is.
    static func removed(_ key: String) -> SettingsResetItem {
        SettingsResetItem(key) { _ in UserDefaults.standard.removeObject(forKey: key) }
    }
}

extension SettingsResetCategory {
    private typealias Defaults = SettingsStore.Defaults

    /// The table `SettingsStore.resetToDefaults()` walks, so the dialog cannot name what the reset
    /// forgets, nor the reset do what the dialog leaves out.
    @MainActor
    var items: [SettingsResetItem] {
        switch self {
        case .providers:
            return [
                SettingsResetItem("claudeProviderEnabled") { $0.claudeProviderEnabled = Defaults.claudeProviderEnabled },
                SettingsResetItem("codexProviderEnabled") { $0.codexProviderEnabled = Defaults.codexProviderEnabled },
                SettingsResetItem("antigravityProviderEnabled") {
                    $0.antigravityProviderEnabled = Defaults.antigravityProviderEnabled
                },
                SettingsResetItem("grokProviderEnabled") { $0.grokProviderEnabled = Defaults.grokProviderEnabled },
                SettingsResetItem("mistralProviderEnabled") { $0.mistralProviderEnabled = Defaults.mistralProviderEnabled },
            ]
        case .refresh:
            return [
                SettingsResetItem("refreshIntervalSeconds") { $0.refreshIntervalSeconds = Defaults.refreshIntervalSeconds },
            ]
        case .menuBar:
            return [
                .published(SettingsStore.showInMenuBarKey) { $0.showInMenuBar = Defaults.showInMenuBar },
                SettingsResetItem("menuBarNumberMode") { $0.menuBarNumberMode = Defaults.menuBarNumberMode },
                SettingsResetItem("menuBarHiddenServices") { $0.menuBarHiddenServicesRaw = Defaults.menuBarHiddenServicesRaw },
                SettingsResetItem("agentsShowInMenuBar") { $0.agentsShowInMenuBar = Defaults.agentsShowInMenuBar },
            ]
        case .figures:
            return [
                SettingsResetItem(SettingsStore.showsRemainingKey) { $0.showsRemaining = Defaults.showsRemaining },
                .published(SettingsStore.agentsCPUScaleKey) { $0.agentsCPUScale = Defaults.agentsCPUScale },
            ]
        case .island:
            return [
                .published(SettingsStore.virtualNotchEnabledKey) { $0.virtualNotchEnabled = Defaults.virtualNotchEnabled },
                SettingsResetItem("hasOpenedIslandAfterUpdate") {
                    $0.hasOpenedIslandAfterUpdate = Defaults.hasOpenedIslandAfterUpdate
                },
            ]
        case .pet:
            return [
                .published(SettingsStore.petEnabledKey) { $0.petEnabled = Defaults.petEnabled },
                .published(SettingsStore.earsEnabledKey) { $0.earsEnabled = Defaults.earsEnabled },
                // One choice under two keys.
                .published(SettingsStore.petAnimalKey) { $0.petChoice = Defaults.petChoice },
                .published(SettingsStore.petPaletteKey) { $0.petChoice = Defaults.petChoice },
            ]
        case .alerts:
            return [
                SettingsResetItem("notificationsEnabled") { $0.notificationsEnabled = Defaults.notificationsEnabled },
                SettingsResetItem("threshold80") { $0.threshold80 = Defaults.threshold80 },
                SettingsResetItem("threshold95") { $0.threshold95 = Defaults.threshold95 },
                SettingsResetItem("providerProblemsEnabled") {
                    $0.providerProblemsEnabled = Defaults.providerProblemsEnabled
                },
                SettingsResetItem("paceAlertsEnabled") { $0.paceAlertsEnabled = Defaults.paceAlertsEnabled },
                SettingsResetItem("paceAlertLeadMinutes") { $0.paceAlertLeadMinutes = Defaults.paceAlertLeadMinutes },
                SettingsResetItem("resetAlertsEnabled") { $0.resetAlertsEnabled = Defaults.resetAlertsEnabled },
                SettingsResetItem("unusedWeekAlertsEnabled") {
                    $0.unusedWeekAlertsEnabled = Defaults.unusedWeekAlertsEnabled
                },
                SettingsResetItem("quietHoursEnabled") { $0.quietHoursEnabled = Defaults.quietHoursEnabled },
                SettingsResetItem("quietHoursStart") { $0.quietHoursStart = Defaults.quietHoursStart },
                SettingsResetItem("quietHoursEnd") { $0.quietHoursEnd = Defaults.quietHoursEnd },
                SettingsResetItem("dailySummaryEnabled") { $0.dailySummaryEnabled = Defaults.dailySummaryEnabled },
                SettingsResetItem("dailySummaryHour") { $0.dailySummaryHour = Defaults.dailySummaryHour },
                SettingsResetItem("lastDailySummaryDay") { $0.lastDailySummaryDay = Defaults.lastDailySummaryDay },
                SettingsResetItem("agentsNotifyNeedsYou") { $0.agentsNotifyNeedsYou = Defaults.agentsNotifyNeedsYou },
                SettingsResetItem("agentsNeedsYouBypassQuietHours") {
                    $0.agentsNeedsYouBypassQuietHours = Defaults.agentsNeedsYouBypassQuietHours
                },
                SettingsResetItem("agentsNotifyDone") { $0.agentsNotifyDone = Defaults.agentsNotifyDone },
                // "Already alerted at 80%" is state the old thresholds produced; after a reset the
                // new ones should be able to speak. One call clears the four keys.
                SettingsResetItem(UsageNotifier.firedLevelsKey) { _ in UsageNotifier.shared.forgetFiredState() },
                SettingsResetItem(UsageNotifier.firedWindowsKey) { _ in UsageNotifier.shared.forgetFiredState() },
                SettingsResetItem(UsageNotifier.usedUpWindowsKey) { _ in UsageNotifier.shared.forgetFiredState() },
                SettingsResetItem(UsageNotifier.providerProblemsKey) { _ in UsageNotifier.shared.forgetFiredState() },
            ]
        case .permissions:
            return [
                SettingsResetItem("agentsAnswerPermissions") { $0.agentsAnswerPermissions = Defaults.agentsAnswerPermissions },
            ]
        case .keyboard:
            return [
                .published(SettingsStore.answerHotkeysEnabledKey) { $0.answerHotkeysEnabled = Defaults.answerHotkeysEnabled },
                .published(SettingsStore.islandHotkeyEnabledKey) { $0.islandHotkeyEnabled = Defaults.islandHotkeyEnabled },
            ]
        case .keepAwake:
            return [
                SettingsResetItem("keepAwakeFloorEnabled") { $0.keepAwakeFloorEnabled = Defaults.keepAwakeFloorEnabled },
                SettingsResetItem(SettingsStore.keepAwakeThermalGuardKey) {
                    $0.keepAwakeThermalGuardEnabled = Defaults.keepAwakeThermalGuardEnabled
                },
                SettingsResetItem("keepAwakeDurationMinutes") {
                    $0.keepAwakeDurationMinutes = Defaults.keepAwakeDurationMinutes
                },
            ]
        case .api:
            return [
                SettingsResetItem("claudeWeeklyBudgetUSD") { $0.claudeWeeklyBudgetUSD = Defaults.claudeWeeklyBudgetUSD },
                SettingsResetItem("preferAdminWhenAvailable") {
                    $0.preferAdminWhenAvailable = Defaults.preferAdminWhenAvailable
                },
                SettingsResetItem("anthropicBetaHeader") { $0.anthropicBetaHeader = Defaults.anthropicBetaHeader },
            ]
        case .dashboard:
            // Choices that live in the views and state objects rather than in a property of the
            // store. They are still preferences, so a reset that leaves them behind isn't one.
            return [
                // It skips a selection it believes is the default already, and its `@AppStorage` can lag
                // a write made elsewhere, so the key goes too.
                .published(DashboardState.selectionKey) { _ in DashboardState.shared.resetSelection() },
                .removed(SettingsStore.popoverTabKey),
                // The Limits tab's window switch, and its Chats / Projects choice per provider.
                .removed(LimitsRules.windowKey),
                .removed(LimitsRules.groupingKey),
                // What 3.x kept of the popover's heights per tab; 4.0 writes nothing there.
                .removed(PopoverHeightRules.fixedHeightsKey),
            ]
        case .tour:
            return [
                // It may also set `launchAtLoginOffered`, which belongs to no category: that is
                // what keeps the dialog's word that Launch at login stays as it is.
                SettingsResetItem(SettingsStore.hasSeenOnboardingKey) { $0.forgetTourSeen() },
                SettingsResetItem("agentsHooksPromptDismissed") {
                    $0.agentsHooksPromptDismissed = Defaults.agentsHooksPromptDismissed
                },
                SettingsResetItem("agentsHooksPromptNotified") {
                    $0.agentsHooksPromptNotified = Defaults.agentsHooksPromptNotified
                },
            ]
        }
    }
}
