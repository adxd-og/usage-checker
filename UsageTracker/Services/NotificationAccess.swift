import AppKit
import Foundation
import UserNotifications

/// What macOS lets Brioche deliver (spec 2026-12-23 UX pass § U3, O3 and O4).
/// `UNNotificationSettings` has no initialiser of its own, so the rule takes its four fields.
enum NotificationAccess: Equatable, Sendable {
    /// Never asked.
    case notAsked
    /// The user said no, or allowed them and left both banners and Notification Centre off:
    /// nothing arrives. The lock screen alone does not count: nobody at work on the Mac sees it.
    case denied
    /// Delivered without a banner: provisional, or allowed with banners off and Notification
    /// Centre on. Notification Centre only.
    case quiet
    case allowed

    static func access(
        authorization: UNAuthorizationStatus, alerts: UNNotificationSetting, alertStyle: UNAlertStyle,
        notificationCentre: UNNotificationSetting
    ) -> NotificationAccess {
        switch authorization {
        case .notDetermined: return .notAsked
        case .denied: return .denied
        case .provisional: return .quiet
        case .authorized, .ephemeral:
            if alerts == .enabled, alertStyle != .none { return .allowed }
            return notificationCentre == .enabled ? .quiet : .denied
        @unknown default: return .notAsked
        }
    }

    /// Something sent now reaches the user somewhere.
    var canDeliver: Bool { self == .allowed || self == .quiet }
}

/// The notification centre as this package uses it, so a test can stand in for it.
struct NotificationAccessClient: Sendable {
    var read: @Sendable () async -> NotificationAccess
    /// Raises macOS's dialog the first time; later calls answer from memory. Returns once answered.
    var request: @Sendable () async -> Void

    static let live = NotificationAccessClient(
        read: {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            return NotificationAccess.access(
                authorization: settings.authorizationStatus,
                alerts: settings.alertSetting,
                alertStyle: settings.alertStyle,
                notificationCentre: settings.notificationCenterSetting
            )
        },
        request: {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    )
}

/// What launch does about notifications (spec 2026-12-23 UX pass § U3, O3).
enum NotificationLaunch {
    /// While the tour has not been finished, launch requests nothing: the tour's Notifications
    /// card asks, after saying what the alerts are, and the tour's end asks where the card was
    /// passed over (`tourEnded`). macOS answers from memory once it has been asked, so a launch
    /// raises a dialog only where Brioche went away before the one at the tour's end was answered.
    static func asksAtLaunch(hasSeenOnboarding: Bool) -> Bool {
        hasSeenOnboarding
    }

    /// Ask if this launch may, wait for the answer, and send the one-time hooks banner only when
    /// macOS would show it: it is marked as sent the moment it is scheduled.
    @MainActor
    static func run(hasSeenOnboarding: Bool, client: NotificationAccessClient, promptForHooks: () -> Void) async {
        if asksAtLaunch(hasSeenOnboarding: hasSeenOnboarding) {
            await client.request()
        }
        if await client.read().canDeliver {
            promptForHooks()
        }
    }

    /// The tour is over, by any way out. Nothing may be left never asked: until macOS has been, a
    /// limit alert is neither posted nor marked as sent, and waits (`UsageNotifier`).
    static func asksAtTourEnd(_ access: NotificationAccess) -> Bool {
        access == .notAsked
    }

    @MainActor
    static func tourEnded(client: NotificationAccessClient) async {
        guard asksAtTourEnd(await client.read()) else { return }
        await client.request()
    }
}

/// System Settings › Notifications: Brioche's own page where this macOS takes the id, else the list.
enum SystemNotificationSettings {
    static func urls(bundleID: String) -> [URL] {
        [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)",
            "x-apple.systempreferences:com.apple.preference.notifications?id=\(bundleID)",
            "x-apple.systempreferences:com.apple.preference.notifications",
        ].compactMap(URL.init(string:))
    }

    @MainActor
    static func open(bundleID: String = Bundle.main.bundleIdentifier ?? "com.usagetracker.app") {
        for url in urls(bundleID: bundleID) where NSWorkspace.shared.open(url) {
            return
        }
    }
}
