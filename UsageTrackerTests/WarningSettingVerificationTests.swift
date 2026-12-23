import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2, O31: every "near the limit" starts at the final warning the user
/// set in Settings › Notifications, not at the first warning and not at a number of the app's own.
/// `SettingsStore` writes to the host app's preferences, so the domain is put back afterwards.
final class WarningSettingVerificationTests: XCTestCase {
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
    func testTheLineEverySurfaceReadsIsTheFinalWarningAsItIsSet() {
        let settings = SettingsStore.shared
        settings.threshold80 = 75
        settings.threshold95 = 92
        XCTAssertEqual(settings.finalWarningPercent, 92)
        settings.threshold95 = 85
        XCTAssertEqual(settings.finalWarningPercent, 85)
    }
}
