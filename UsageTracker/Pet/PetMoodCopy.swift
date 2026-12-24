import Foundation

/// Every word the pet says (notch-island spec 2026-10-29 § 3.5 "Mood rule", § 3.8; the label's
/// and the hint's words: UX pass 2026-12-23 § U5, S28): the mood line under the habitat and what
/// VoiceOver reads for the habitat, one per mood, the label never empty and the hint only where
/// there is something to do. Percentages go through `PercentDisplay`, so "used" or "left" follows the
/// user's setting; Claude's sign-in words are `ClaudeSignInCopy`'s, keep awake's clock is the
/// card's.
enum PetMoodCopy {
    // MARK: - The mood line

    static let nothingOnLine = "Nothing on"

    /// The line under the habitat; nil while the pet is idle.
    static func line(
        for mood: PetMood,
        mode: PercentDisplay.Mode,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String? {
        switch mood {
        case .needsYou(let waiting):
            return waiting.count == 1 ? waitingLine(project: waiting[0].projectName) : NeedsYouCopy.count(waiting.count)
        case .claudeSignedOut(let recovery):
            return ClaudeSignInCopy.petLine(recovery)
        case .alert(let alert):
            return "\(alert.serviceName) \(windowWord(alert.bucket)) \(PercentDisplay.percentPhrase(alert.usedPercent, mode: mode))"
        case .keepAwakeNight(let deadline):
            return "Awake until \(KeepAwakeCopy.clock(deadline, now: now, calendar: calendar, locale: locale))"
        case .working(let count):
            return "\(count) working"
        case .nothingOn:
            return nothingOnLine
        case .idle:
            return nil
        }
    }

    /// "Usage tracker needs you"; a session with no project name is "An agent". A folder's name is
    /// an agent's text and is written as beside Allow (`AgentToolSummary.shownProject`): the ear's
    /// tooltip is drawn over other apps, and VoiceOver says the line aloud.
    static func waitingLine(project: String) -> String {
        let name = AgentToolSummary.shownProject(project).trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(name.isEmpty ? "An agent" : name) needs you"
    }

    /// Several, as VoiceOver hears it from the pet and from the ear: "2 agents need you".
    static func waitingAgents(_ count: Int) -> String {
        "\(count) agents need you"
    }

    /// A window as the line names it after the provider: the tile's short label, the plain
    /// window words of session and weekly windows in lower case ("week", "session", "weekly",
    /// "credits"), a model's name as it is ("Opus", or an Antigravity model's own name).
    static func windowWord(_ bucket: UsageBucket) -> String {
        let label = OMProviderTile.shortLabel(for: bucket)
        guard bucket.kind == .session || bucket.kind == .weekly else { return label }
        return label.prefix(1).lowercased() + String(label.dropFirst())
    }

    // MARK: - VoiceOver

    /// The habitat's accessibility label: the pet and what is going on. What it does is
    /// `accessibilityHint(for:)`. `petName` is the manifest's name ("Cat").
    static func accessibilityLabel(
        for mood: PetMood,
        petName: String,
        mode: PercentDisplay.Mode,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        switch mood {
        case .needsYou(let waiting):
            return waiting.count == 1
                ? "\(petName): \(waitingLine(project: waiting[0].projectName))"
                : "\(petName): \(waitingAgents(waiting.count))"
        case .claudeSignedOut(let recovery):
            return "\(petName): \(ClaudeSignInCopy.petLine(recovery))"
        case .alert(let alert):
            let reading = PercentDisplay.spoken(alert.usedPercent, mode: mode)
            return "\(petName): \(alert.serviceName) \(windowWord(alert.bucket)) \(reading)"
        case .keepAwakeNight(let deadline):
            let clock = KeepAwakeCopy.clock(deadline, now: now, calendar: calendar, locale: locale)
            return "\(petName) is asleep, the Mac stays awake until \(clock)"
        case .working(let count):
            return "\(petName): \(count) working"
        case .nothingOn:
            return "\(petName) is asleep, nothing is on"
        case .idle:
            return "\(petName), idle"
        }
    }

    /// What activating the habitat does, as VoiceOver's hint. No gesture is named: VoiceOver says
    /// its own. Empty where there is nothing to do.
    static func accessibilityHint(for mood: PetMood) -> String {
        switch mood {
        case .needsYou(let waiting):
            return waiting.count == 1 ? "Goes to the agent" : "Shows the agents that need you"
        case .claudeSignedOut(let recovery):
            switch recovery {
            case .signIn: return "Starts Claude's sign-in"
            case .install: return "Opens Claude Code's install page"
            case .keychainAccess: return "Opens \(SettingsTab.advanced.rawValue) settings"
            case .noAction: return ""
            }
        case .alert(let alert):
            return "Opens \(alert.serviceName)"
        case .keepAwakeNight:
            return "Opens keep awake"
        case .working, .idle:
            return "Pats the pet"
        case .nothingOn:
            return "Opens \(SettingsTab.providers.rawValue) settings"
        }
    }
}
