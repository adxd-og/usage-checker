import Foundation

/// The words of the What's new window around its cards, the names its controls have in Settings, and
/// what VoiceOver reads for a card (features 4.5 § F9). The cards' own words are `WhatsNewContent`'s.
enum WhatsNewCopy {
    static let windowTitle = "What's new"
    static let doneButton = "Done"
    static let updateHooksButton = "Update hooks"
    static let whereToFindIt = "Find this again in \(SettingsPath.path(.general))."

    static func heading(_ version: ReleaseVersion) -> String {
        "What's new in Brioche \(version.text)"
    }

    /// Above an older release's cards; nil for the newest, which the heading names.
    static func sectionHeader(_ version: ReleaseVersion, newest: ReleaseVersion?) -> String? {
        version == newest ? nil : "From Brioche \(version.text)"
    }

    /// What stands under a card's title, in one breath: its sentence, then the line and the failure.
    static func spoken(_ card: WhatsNewCard, note: String?, error: String?) -> String {
        spelledOut([card.text, note, error].compactMap { $0 }.joined(separator: " "))
    }

    /// ⌃⌥⌘↩ in words: the symbols are for the eye.
    static func spelledOut(_ text: String) -> String {
        text.replacingOccurrences(of: Hotkey.allow.symbols, with: "Control-Option-Command-Return")
            .replacingOccurrences(of: Hotkey.deny.symbols, with: "Control-Option-Command-Delete")
    }

    static let hooksUpdated = "The hooks are up to date."
    static let hooksMissing = "A row can say what ended a turn once Claude Code's hooks are installed, in \(SettingsPath.path(.integrations))."
    static let limitAlertsNeed = "\"\(NotificationsSettingsCopy.limitsTitle)\" is off in \(SettingsPath.path(.notifications)), so this alert is not sent."

    /// `title` is the warning at the top of Settings › Notifications, where the way out is.
    static func notificationsBlocked(_ title: String) -> String {
        "\(title): see \(SettingsPath.path(.notifications))."
    }

    /// The name of the control's row in Settings, drawn beside it: a card implies no more than its
    /// switch does.
    static func controlLabel(_ control: WhatsNewControl) -> String {
        switch control {
        case .updateHooks: return IntegrationsSettingsCopy.hooksTitle
        case .limitAlerts: return NotificationsSettingsCopy.resetTitle
        case .answerKeys: return HotkeyCopy.answersTitle
        case .heatGuard: return GeneralSettingsCopy.keepAwakeThermalTitle
        }
    }

    /// Under the name: where that row is.
    static func controlPlace(_ control: WhatsNewControl) -> String {
        "Also in \(place(control))."
    }

    private static func place(_ control: WhatsNewControl) -> String {
        switch control {
        // Codex has a row called Hooks too.
        case .updateHooks: return SettingsPath.path(.integrations, IntegrationsSettingsCopy.claudeHeader)
        case .limitAlerts: return SettingsPath.path(.notifications)
        case .answerKeys: return SettingsPath.path(.integrations)
        case .heatGuard: return SettingsPath.path(.general)
        }
    }
}
