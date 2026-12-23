import SwiftUI

/// What a page of the tour offers and which keys press it (spec 2026-12-23 UX pass § U3, O13 and
/// S16).
enum OnboardingRules {
    static func showsBack(page: OnboardingPage) -> Bool {
        page != .welcome
    }

    /// The last page has Start tracking, which ends the tour as Skip would, so Esc has nothing to
    /// press there.
    static func showsSkip(page: OnboardingPage) -> Bool {
        page != .ready
    }

    /// Continue and Start tracking: plain Return. `.return` as a shortcut is ⌘Return.
    static let forwardShortcut: KeyboardShortcut = .defaultAction
    /// Skip: Esc.
    static let skipShortcut: KeyboardShortcut = .cancelAction

    /// The last page's Launch at login switch before the user touches it (§ U3, O14): on the
    /// first time the tour offers it, and after that as macOS has it.
    static func launchAtLoginDefault(status: LoginItemStatus, offeredBefore: Bool) -> Bool {
        LoginItemRules.isOn(status) || !offeredBefore
    }

    /// Start tracking: the switch is applied once, here, while the window is still open. Skip and
    /// a close go past it and change nothing about the login item.
    @MainActor
    static func finish(launchAtLogin: Bool, loginItem: LoginItemModel, close: () -> Void) {
        loginItem.set(launchAtLogin)
        close()
    }
}
