import UserNotifications
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O3 and O4: what macOS lets Brioche deliver, read from the
/// authorization and from whether a banner is drawn at all.
final class NotificationAccessTests: XCTestCase {
    private func access(
        _ authorization: UNAuthorizationStatus, alerts: UNNotificationSetting = .enabled, style: UNAlertStyle = .banner
    ) -> NotificationAccess {
        NotificationAccess.access(authorization: authorization, alerts: alerts, alertStyle: style)
    }

    func testTheTwoPlainAnswers() {
        XCTAssertEqual(access(.notDetermined, alerts: .notSupported, style: .none), .notAsked)
        XCTAssertEqual(access(.denied, alerts: .disabled, style: .none), .denied)
    }

    func testAllowedMeansABannerIsDrawn() {
        XCTAssertEqual(access(.authorized), .allowed)
        XCTAssertEqual(access(.authorized, style: .alert), .allowed)
    }

    /// Provisional, or allowed with the banner style None: it lands in Notification Centre unseen.
    func testDeliveredWithoutABannerIsQuiet() {
        XCTAssertEqual(access(.provisional), .quiet)
        XCTAssertEqual(access(.authorized, alerts: .disabled), .quiet)
        XCTAssertEqual(access(.authorized, style: .none), .quiet)
    }

    func testOnlyAllowedAndQuietDeliverAnything() {
        XCTAssertTrue(NotificationAccess.allowed.canDeliver)
        XCTAssertTrue(NotificationAccess.quiet.canDeliver)
        XCTAssertFalse(NotificationAccess.notAsked.canDeliver)
        XCTAssertFalse(NotificationAccess.denied.canDeliver)
    }
}
