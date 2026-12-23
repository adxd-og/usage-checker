import AppKit
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O27: the floating window keeps "whether it was open". The builder's
/// cases cover the stored flag; this one covers the close that has to clear it, through the window
/// delegate's callback, with no window made.
///
/// Writes the host app's real preferences domain, so the whole domain is captured before each
/// test and put back afterwards.
final class FloatingWindowCloseVerificationTests: XCTestCase {
    private var savedDomain: [String: Any]?
    private var domainName: String {
        Bundle.main.bundleIdentifier ?? "com.usagetracker.app"
    }

    override func setUp() {
        super.setUp()
        savedDomain = UserDefaults.standard.persistentDomain(forName: domainName)
    }

    override func tearDown() {
        AppDomainRestore.restore(savedDomain, domainName: domainName)
        super.tearDown()
    }

    @MainActor
    func testAWindowTheUserClosedDoesNotComeBackAtTheNextLaunch() {
        FloatingWindowRules.remember(isOpen: true, in: .standard)

        FloatingWindowController.shared.windowWillClose(Notification(name: NSWindow.willCloseNotification))

        XCTAssertFalse(FloatingWindowRules.wasOpen(in: .standard))
    }
}
