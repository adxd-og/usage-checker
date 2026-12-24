import Foundation

/// The words of the keys (features 4.5 § F7), in Settings and on the strip.
enum HotkeyCopy {
    static let answersTitle = "Answer requests from the keyboard"
    static let answersCaption = "\(Hotkey.allow.symbols) allows and \(Hotkey.deny.symbols) denies the one request that waits. With several waiting, either key opens the island."
    static let answersHelp = "Control-Option-Command-Return allows and Control-Option-Command-Delete denies, from any other app: while the agent's own terminal is in front, its prompt is answered there. What will run is in the island, and on the notification when Brioche sends one; a line at the top of the screen then says what was answered. While Brioche holds a request the two combinations go to it and not to the app in front; the rest of the time they are other apps'. In the half second after an agent begins to wait, or one of several stops, nothing is answered and Brioche says so. The keys do nothing while the screen is locked, or while this login is not the one on screen."

    /// The line under the switch. Without `requestsAreHeld` (the switch above it) no new request is
    /// held, so an old refusal would be the wrong thing to read. A request held before that switch
    /// went off keeps its keys while it waits.
    static func answersNote(isOn: Bool, requestsAreHeld: Bool, refusals: [Hotkey: OSStatus]) -> SettingsCaption? {
        guard isOn else { return nil }
        guard requestsAreHeld else {
            return SettingsCaption(
                text: "No new request waits here while \(IntegrationsSettingsCopy.permissionsTitle) is off.", token: .warning
            )
        }
        return refusal(refusals, of: Hotkey.answers, again: "Brioche asks again when a request comes and none is waiting.")
    }

    static let islandTitle = "Open Brioche from the keyboard"
    static let islandCaption = "\(Hotkey.island.symbols) opens the island on the display with the pointer, and closes it."
    static let islandHelp = "Control-Option-Command-Space. While this is on the combination goes to Brioche and not to the app in front. It does nothing while the screen is locked, or while this login is not the one on screen."

    /// A switch that is off has no refusal: `HotkeyController` forgets it with the switch.
    static func islandNote(refusals: [Hotkey: OSStatus]) -> SettingsCaption? {
        refusal(refusals, of: [.island], again: "To ask again, turn this off and on.")
    }

    /// Which of `keys` macOS refused and why, then `again`: when they are asked for next. nil when it
    /// refused none. macOS refuses a combination that another app has reserved; one that an app uses
    /// without reserving it goes to Brioche, which the switch's help says.
    static func refusal(_ refusals: [Hotkey: OSStatus], of keys: [Hotkey], again: String) -> SettingsCaption? {
        var reserved: [String] = []
        var sentences: [String] = []
        for key in keys {
            guard let status = refusals[key] else { continue }
            if status == Hotkey.takenStatus {
                reserved.append(key.symbols)
            } else {
                sentences.append("macOS refused \(key.symbols) (error \(status)).")
            }
        }
        if !reserved.isEmpty {
            let combinations = reserved.joined(separator: " and ")
            let them = reserved.count == 1 ? "it" : "them"
            sentences.insert(
                "Another app has reserved \(combinations) for itself, so Brioche cannot use \(them).", at: 0
            )
        }
        guard !sentences.isEmpty else { return nil }
        return SettingsCaption(text: (sentences + [again]).joined(separator: " "), token: .warning)
    }

    static let notAnsweredTitle = "Not answered"

    /// What to do next.
    static func notAnswered(_ miss: HotkeyMiss) -> String {
        switch miss {
        case .early, .keyStillDown: "Press again."
        case .expired: "The request ran out. Answer it in the terminal."
        }
    }
}
