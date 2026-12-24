import Foundation

/// "End when the Mac overheats with the lid closed", wherever its switch is: Settings › General and
/// the What's new card. The setting first, at once, then an armed helper, which is sent the setting
/// as it reads when the call goes out (`KeepAwakeModel.thermalGuardChanged`).
@MainActor
enum HeatGuardSwitch {
    static let tellHelper: @MainActor () async -> Void = { await KeepAwakeModel.shared.thermalGuardChanged() }

    /// The task is the helper's part, for whoever waits for it.
    @discardableResult
    static func set(
        _ isOn: Bool, settings: SettingsStore = .shared,
        tellHelper: @escaping @MainActor () async -> Void = HeatGuardSwitch.tellHelper
    ) -> Task<Void, Never> {
        settings.keepAwakeThermalGuardEnabled = isOn
        return Task { await tellHelper() }
    }
}
