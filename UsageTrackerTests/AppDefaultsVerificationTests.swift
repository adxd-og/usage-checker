import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P8, line 76: a test host's suite is "emptied on first use", so
/// nothing an earlier run left is read by the next one. A suite of this class's own, beside the host's.
final class AppDefaultsVerificationTests: XCTestCase {
    /// What a run that died half way can leave: a setting, a mark of the notifier's, a view's choice.
    func testEverythingACrashedRunLeftInItsSuiteIsGoneAsTheNextOneOpensIt() throws {
        let suite = AppDefaults.suiteName(forHostAt: Bundle.main.bundlePath + "#AppDefaultsVerificationTests")
        let crashed = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { crashed.removePersistentDomain(forName: suite) }
        crashed.set(false, forKey: "claudeProviderEnabled")
        crashed.set(["claude:five_hour": 95], forKey: "notifierFiredLevels")
        crashed.set("limits", forKey: "dashboardTab")

        let next = AppDefaults.open(.testHost(suite: suite))

        XCTAssertEqual(next.persistentDomain(forName: suite)?.keys.sorted() ?? [], [])
    }
}
