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
    /// first time the tour offers it, and after that as macOS has it. A temporary copy is never
    /// offered as a login item, and never takes an installed one's away.
    static func launchAtLoginDefault(
        status: LoginItemStatus, offeredBefore: Bool, isTemporaryCopy: Bool = false
    ) -> Bool {
        LoginItemRules.isOn(status) || (!offeredBefore && !isTemporaryCopy)
    }

    /// Start tracking: the switch is applied once, here, while the window is still open. Skip and
    /// a close go past it and change nothing about the login item. False: macOS has more to say,
    /// so the page stays to say it.
    @MainActor
    @discardableResult
    static func finish(launchAtLogin: Bool, loginItem: LoginItemModel, close: () -> Void) -> Bool {
        loginItem.set(launchAtLogin)
        guard settles(status: loginItem.status, error: loginItem.error) else { return false }
        close()
        return true
    }

    /// Nothing under the switch to read: neither an approval to give nor a refusal.
    static func settles(status: LoginItemStatus, error: String?) -> Bool {
        LoginItemRules.note(status) == nil && error == nil
    }

    /// After Start tracking has acted and the page stayed, the button only closes the tour.
    static func lastButton(afterStart: Bool) -> String {
        afterStart ? "Done" : "Start tracking"
    }
}
