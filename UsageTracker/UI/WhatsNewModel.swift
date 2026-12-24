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
    /// From a press until the next read of the hooks lands.
    @Published private(set) var isUpdatingHooks = false

    private let effects: WhatsNewEffects
    /// Reads of the hooks are numbered as they begin. One numbered `readsSettled` or lower is dropped
    /// when it lands: a later one has landed, or the button was pressed since it began.
    private var readsBegun = 0
    private var readsSettled = 0

    init(effects: WhatsNewEffects) {
        self.effects = effects
    }

    /// While the window is up, at Settings › Integrations' cadence; the task's end ends it.
    func follow(
        pause: @MainActor () async -> Void = { try? await Task.sleep(for: IntegrationsHookStatus.cadence) }
    ) async {
        while !Task.isCancelled {
            await refresh()
            await pause()
        }
    }

    /// Also when Brioche comes back to the front. Only a change is published: the window is not drawn
    /// again for every read.
    func refresh() async {
        await readHooks()
        let answer = await effects.readAccess()
        if answer != access { access = answer }
    }

    private func readHooks() async {
        readsBegun += 1
        let read = readsBegun
        let install = await effects.readHooks()
        guard read > readsSettled else { return }
        readsSettled = read
        if install != hooks { hooks = install }
        if isUpdatingHooks { isUpdatingHooks = false }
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
        guard control == .updateHooks, !isUpdatingHooks else { return }
        isUpdatingHooks = true
        readsSettled = readsBegun
        do {
            try effects.updateHooks()
            hooksWereUpdated = true
            hooksError = nil
        } catch {
            hooksError = IntegrationsSettingsCopy.failure(error)
        }
        await readHooks()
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
            hooksAreUpdating: model.isUpdatingHooks,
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
