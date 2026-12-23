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
}
