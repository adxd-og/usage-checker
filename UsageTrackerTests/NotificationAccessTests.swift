import UserNotifications
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O3 and O4: what macOS lets Brioche deliver, read from the
/// authorization, from whether a banner is drawn at all, and from whether Notification Centre keeps it.
final class NotificationAccessTests: XCTestCase {
    private func access(
        _ authorization: UNAuthorizationStatus, alerts: UNNotificationSetting = .enabled, style: UNAlertStyle = .banner,
        centre: UNNotificationSetting = .enabled
    ) -> NotificationAccess {
        NotificationAccess.access(
            authorization: authorization, alerts: alerts, alertStyle: style, notificationCentre: centre
        )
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

    /// "They land in Notification Centre" is true only while macOS keeps them there. With banners
    /// and the centre both off nothing is seen, so nothing may be sent once and for all.
    func testABannerOrNotificationCentreIsWhatDelivers() {
        for centre: UNNotificationSetting in [.enabled, .disabled] {
            let withBanner = access(.authorized, centre: centre)
            XCTAssertEqual(withBanner, .allowed, "centre \(centre.rawValue)")
            XCTAssertTrue(withBanner.canDeliver)
        }
        let noBanner: [(alerts: UNNotificationSetting, style: UNAlertStyle)] = [
            (.disabled, .banner), (.enabled, .none), (.disabled, .none),
        ]
        for off in noBanner {
            let banners = "alerts \(off.alerts.rawValue), style \(off.style.rawValue)"
            let kept = access(.authorized, alerts: off.alerts, style: off.style, centre: .enabled)
            XCTAssertEqual(kept, .quiet, banners)
            XCTAssertTrue(kept.canDeliver)

            for centre: UNNotificationSetting in [.disabled, .notSupported] {
                let unseen = access(.authorized, alerts: off.alerts, style: off.style, centre: centre)
                XCTAssertEqual(unseen, .denied, "\(banners), centre \(centre.rawValue)")
                XCTAssertFalse(unseen.canDeliver)
            }
        }
    }

    /// Provisional is Notification Centre alone, by macOS's own rule.
    func testProvisionalStaysQuiet() {
        for centre: UNNotificationSetting in [.enabled, .disabled] {
            let access = access(.provisional, alerts: .disabled, style: .none, centre: centre)
            XCTAssertEqual(access, .quiet, "centre \(centre.rawValue)")
            XCTAssertTrue(access.canDeliver)
        }
    }

    func testOnlyAllowedAndQuietDeliverAnything() {
        XCTAssertTrue(NotificationAccess.allowed.canDeliver)
        XCTAssertTrue(NotificationAccess.quiet.canDeliver)
        XCTAssertFalse(NotificationAccess.notAsked.canDeliver)
        XCTAssertFalse(NotificationAccess.denied.canDeliver)
    }
}
