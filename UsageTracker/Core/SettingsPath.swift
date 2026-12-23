import Foundation

/// The one way a sentence names a place in Settings (spec 2026-12-23 UX pass § U3, O30 / S9):
/// "Settings › Integrations", from the tab's own name. `NothingOnCopy` (compiled into the widget,
/// which has no `SettingsTab`) spells its path out.
enum SettingsPath {
    static let separator = " › "

    /// `rest`: what is on the tab, outermost first.
    static func path(_ tab: SettingsTab, _ rest: String...) -> String {
        (["Settings", tab.rawValue] + rest).joined(separator: separator)
    }
}
