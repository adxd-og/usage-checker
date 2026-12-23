import Foundation

/// The words of the keys (features 4.5 § F7), in Settings and on the strip.
enum HotkeyCopy {
    static let notAnsweredTitle = "Not answered"

    /// What to do next.
    static func notAnswered(_ miss: HotkeyMiss) -> String {
        switch miss {
        case .early, .keyStillDown: "Press again."
        case .expired: "The request ran out. Answer it in the terminal."
        }
    }
}
