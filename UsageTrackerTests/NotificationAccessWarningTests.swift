import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O4: every switch on the tab could be on while macOS delivered
/// nothing, and the tab said nothing about it.
final class NotificationAccessWarningTests: XCTestCase {
    func testDeniedSaysNothingArrives() {
        XCTAssertEqual(
            NotificationsSettingsCopy.accessWarning(.denied),
            NotificationsSettingsCopy.AccessWarning(
                title: "macOS blocks Brioche's notifications",
                caption: "Nothing on this page is shown until macOS lets Brioche show it.",
                action: .openSystemSettings
            )
        )
    }

    func testQuietSaysWhereTheyGo() {
        XCTAssertEqual(
            NotificationsSettingsCopy.accessWarning(.quiet),
            NotificationsSettingsCopy.AccessWarning(
                title: "macOS delivers Brioche's notifications silently",
                caption: "They land in Notification Centre without a banner.",
                action: .openSystemSettings
            )
        )
    }

    func testAllowedSaysNothing() {
        XCTAssertNil(NotificationsSettingsCopy.accessWarning(.allowed))
    }

    /// A tour quit half way: macOS drops everything until it is asked, and this is where to ask.
    func testNeverAskedOffersToAsk() {
        XCTAssertEqual(
            NotificationsSettingsCopy.accessWarning(.notAsked),
            NotificationsSettingsCopy.AccessWarning(
                title: "macOS has not been asked about Brioche's notifications",
                caption: "Nothing on this page arrives until you allow them.",
                action: .ask
            )
        )
        XCTAssertEqual(NotificationsSettingsCopy.accessButton(.ask), "Allow notifications")
        XCTAssertEqual(NotificationsSettingsCopy.accessButton(.openSystemSettings), "Open System Settings")
    }

    func testTheButtonOpensBriochesOwnPageFirst() {
        XCTAssertEqual(NotificationsSettingsCopy.openSystemSettingsButton, "Open System Settings")
        XCTAssertEqual(SystemNotificationSettings.urls(bundleID: "a.b").map(\.absoluteString), [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=a.b",
            "x-apple.systempreferences:com.apple.preference.notifications?id=a.b",
            "x-apple.systempreferences:com.apple.preference.notifications",
        ])
    }
}
