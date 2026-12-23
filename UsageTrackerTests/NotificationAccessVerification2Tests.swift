import UserNotifications
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O4, with the session's ruling on the fix round: allowed, with
/// banners unusable, is quiet while Notification Centre is on and blocked while it is not. Banners
/// are unusable too where macOS answers that it does not support alerts, whatever style it names.
final class NotificationBannerSupportVerification2Tests: XCTestCase {
    func testAlertsMacOSDoesNotSupportDrawNoBanner() {
        for style: UNAlertStyle in [.banner, .alert] {
            XCTAssertEqual(
                NotificationAccess.access(
                    authorization: .authorized, alerts: .notSupported, alertStyle: style, notificationCentre: .enabled
                ),
                .quiet, "style \(style.rawValue)"
            )
            XCTAssertEqual(
                NotificationAccess.access(
                    authorization: .authorized, alerts: .notSupported, alertStyle: style, notificationCentre: .disabled
                ),
                .denied, "style \(style.rawValue)"
            )
        }
    }
}
