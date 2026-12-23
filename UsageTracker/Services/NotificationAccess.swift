import Foundation

/// What launch does about notifications (spec 2026-12-23 UX pass § U3, O3).
enum NotificationLaunch {
    /// While the tour has not been finished, launch requests nothing: the tour's Notifications
    /// card asks, after saying what the alerts are. macOS answers from memory once it has been
    /// asked, so a launch after the tour raises a dialog only if the tour's card was passed over.
    static func asksAtLaunch(hasSeenOnboarding: Bool) -> Bool {
        hasSeenOnboarding
    }
}
