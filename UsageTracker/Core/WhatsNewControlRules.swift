import Foundation

/// What decides the cards' controls and the lines under them: one reading of the settings, of Claude
/// Code's hooks and of what macOS allows. How a switch stands is not here: the view binds it.
struct WhatsNewFacts: Equatable, Sendable {
    /// From disk; nil before the first read.
    var hooks: ClaudeHooksInstall?
    var allowedHooks: ClaudeHookAllowance = .unknown
    /// The card's button has worked since the window opened.
    var hooksWereUpdated = false
    /// It was pressed, and what it wrote has not been read back yet.
    var hooksAreUpdating = false
    var hooksError: String?
    /// `LimitAlertSettings.offersTiming`.
    var offersTiming = true
    var limitAlerts = true
    /// nil before the first read.
    var access: NotificationAccess?
    var answerKeys = false
    var requestsAreHeld = true
    var refusals: [Hotkey: OSStatus] = [:]
}

/// A card's control as it is drawn, and the lines under the card's sentence.
struct WhatsNewControlState: Equatable, Sendable {
    enum Shape: Equatable, Sendable {
        case button(title: String, isBusy: Bool)
        case toggle
    }

    /// nil where the control cannot be offered.
    var shape: Shape? = nil
    var note: SettingsCaption? = nil
    var error: String? = nil
}

/// Which control a card gets on this Mac (features 4.5 § F9). Pure. The heat guard's whole card is
/// left out where keep awake is not offered: `WhatsNewRules.offered`.
enum WhatsNewControlRules {
    static func state(_ control: WhatsNewControl, _ facts: WhatsNewFacts) -> WhatsNewControlState {
        switch control {
        case .updateHooks:
            var state = hooks(facts)
            state.error = facts.hooksError
            return state
        case .limitAlerts:
            return limitAlerts(facts)
        case .answerKeys:
            return WhatsNewControlState(
                shape: .toggle,
                note: HotkeyCopy.answersNote(
                    isOn: facts.answerKeys, requestsAreHeld: facts.requestsAreHeld, refusals: facts.refusals
                )
            )
        case .heatGuard:
            return WhatsNewControlState(shape: .toggle)
        }
    }

    /// Hooks of ours that are no set of this build's, or a smaller set than Claude Code may get. A
    /// larger one is not older: Settings' Update takes hooks away there.
    static func hooksAreOlder(_ install: ClaudeHooksInstall, allowed: ClaudeHookAllowance) -> Bool {
        if install.status == .outdated { return true }
        guard let tier = install.tier else { return false }
        return tier < allowed.tier
    }

    /// Settings' own line under the hooks wherever it has one; the card's own words only where it has
    /// none.
    private static func hooks(_ facts: WhatsNewFacts) -> WhatsNewControlState {
        guard let install = facts.hooks else { return WhatsNewControlState() }
        var state = WhatsNewControlState(
            note: IntegrationsSettingsCopy.claudeHooksOffer(installed: install.tier, allowed: facts.allowedHooks)
        )
        if hooksAreOlder(install, allowed: facts.allowedHooks) {
            state.shape = .button(title: WhatsNewCopy.updateHooksButton, isBusy: facts.hooksAreUpdating)
        } else if state.note == nil {
            switch install.status {
            case .notInstalled:
                state.note = SettingsCaption(text: WhatsNewCopy.hooksMissing, token: .secondary)
            case .installed where facts.hooksWereUpdated:
                state.note = SettingsCaption(text: WhatsNewCopy.hooksUpdated, token: .secondary)
            case .installed, .outdated, .conflict:
                break
            }
        }
        return state
    }

    private static func limitAlerts(_ facts: WhatsNewFacts) -> WhatsNewControlState {
        guard facts.offersTiming else {
            return WhatsNewControlState(note: SettingsCaption(text: WhatsNewCopy.limitAlertsNeed, token: .secondary))
        }
        let warning = facts.limitAlerts ? facts.access.flatMap(NotificationsSettingsCopy.accessWarning) : nil
        return WhatsNewControlState(
            shape: .toggle,
            note: warning.map {
                SettingsCaption(text: WhatsNewCopy.notificationsBlocked($0.title), token: .warning)
            }
        )
    }
}
