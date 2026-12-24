import SwiftUI

/// A switch as Settings has it: read from its setting each time, written through the same path.
@MainActor
struct WhatsNewSwitch {
    let isOn: @MainActor () -> Bool
    let set: @MainActor (Bool) -> Void
}

/// What the cards' controls do and read: Settings' own effects (features 4.5 § F9), as closures so
/// that a test writes no hook, asks no helper and takes no key.
@MainActor
struct WhatsNewEffects {
    var limitAlerts: WhatsNewSwitch
    /// `HotkeyController` follows the setting; a key is taken only while a request waits.
    var answerKeys: WhatsNewSwitch
    var heatGuard: WhatsNewSwitch
    var updateHooks: @MainActor () throws -> Void
    var readHooks: @MainActor () async -> ClaudeHooksInstall
    var readAccess: @MainActor () async -> NotificationAccess

    /// `tellHelper`: the heat guard's second effect, a call to the keep-awake helper.
    static func live(
        settings: SettingsStore = .shared,
        tellHelper: @escaping @MainActor () async -> Void = HeatGuardSwitch.tellHelper
    ) -> WhatsNewEffects {
        WhatsNewEffects(
            limitAlerts: WhatsNewSwitch(
                isOn: { settings.resetAlertsEnabled }, set: { settings.resetAlertsEnabled = $0 }
            ),
            answerKeys: WhatsNewSwitch(
                isOn: { settings.answerHotkeysEnabled }, set: { settings.answerHotkeysEnabled = $0 }
            ),
            heatGuard: WhatsNewSwitch(
                isOn: { settings.keepAwakeThermalGuardEnabled },
                set: { HeatGuardSwitch.set($0, settings: settings, tellHelper: tellHelper) }
            ),
            updateHooks: { try AgentHooksPrompt.installClaudeHooks() },
            // Settings › Integrations' own reader, off the main thread.
            readHooks: {
                let paths = IntegrationsPaths.live
                let read = await Task.detached(priority: .utility) { IntegrationsHookStatus.read(paths: paths) }.value
                return ClaudeHooksInstall(status: read.claudeHooks, tier: read.claudeTier)
            },
            readAccess: { await NotificationAccessClient.live.read() }
        )
    }
}

/// The What's new window's state that is no setting: the hooks on disk, what macOS allows, and how
/// the button fared.
@MainActor
final class WhatsNewModel: ObservableObject {
    /// nil before the first read.
    @Published private(set) var hooks: ClaudeHooksInstall?
    @Published private(set) var hooksWereUpdated = false
    @Published private(set) var hooksError: String?
    @Published private(set) var access: NotificationAccess?

    private let effects: WhatsNewEffects

    init(effects: WhatsNewEffects) {
        self.effects = effects
    }

    /// When the window opens and when Brioche comes back to the front.
    func refresh() async {
        hooks = await effects.readHooks()
        access = await effects.readAccess()
    }

    /// The switch of a card that has one; nil for the button. Built at each call, as Settings builds
    /// its own in `body`, so a redraw shows what the setting is then.
    func binding(_ control: WhatsNewControl) -> Binding<Bool>? {
        let toggle: WhatsNewSwitch
        switch control {
        case .limitAlerts: toggle = effects.limitAlerts
        case .answerKeys: toggle = effects.answerKeys
        case .heatGuard: toggle = effects.heatGuard
        case .updateHooks: return nil
        }
        return Binding(get: { toggle.isOn() }, set: { toggle.set($0) })
    }

    func press(_ control: WhatsNewControl) async {
        guard control == .updateHooks else { return }
        do {
            try effects.updateHooks()
            hooksWereUpdated = true
            hooksError = nil
        } catch {
            hooksError = IntegrationsSettingsCopy.failure(error)
        }
        hooks = await effects.readHooks()
    }
}

extension WhatsNewFacts {
    /// Each setting is read as its switch reads it.
    @MainActor
    init(
        settings: SettingsStore, model: WhatsNewModel, allowedHooks: ClaudeHookAllowance, refusals: [Hotkey: OSStatus]
    ) {
        self.init(
            hooks: model.hooks,
            allowedHooks: allowedHooks,
            hooksWereUpdated: model.hooksWereUpdated,
            hooksError: model.hooksError,
            offersTiming: LimitAlertSettings(settings).offersTiming,
            limitAlerts: settings.resetAlertsEnabled,
            access: model.access,
            answerKeys: settings.answerHotkeysEnabled,
            requestsAreHeld: settings.agentsAnswerPermissions,
            refusals: refusals
        )
    }
}
