import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P8, line 76: "not testing → `.standard`; testing → a suite; one
/// bundle path → one name, two → two", and the suite "emptied on first use".
final class AppDefaultsTests: XCTestCase {
    private let cloneA = "/private/tmp/clone-a/build/DerivedData/Build/Products/Debug/Brioche.app"
    private let cloneB = "/private/tmp/clone-b/build/DerivedData/Build/Products/Debug/Brioche.app"

    func testTheAppKeepsItsPreferencesWhereTheyHaveAlwaysBeen() {
        for isDebugBuild in [false, true] {
            XCTAssertEqual(
                AppDefaults.domain(isDebugBuild: isDebugBuild, isRunningTests: false, bundlePath: cloneA), .app
            )
        }
        XCTAssertTrue(AppDefaults.open(.app) === UserDefaults.standard)
    }

    func testATestHostHasASuiteOfItsOwn() {
        XCTAssertEqual(
            AppDefaults.domain(isDebugBuild: true, isRunningTests: true, bundlePath: cloneA),
            .testHost(suite: "com.usagetracker.test-host.5dfe437a3f2e3931")
        )
    }

    /// XCTest's environment around a release copy hides nobody's settings.
    func testAReleaseNeverTakesATestHostsSuite() {
        XCTAssertEqual(AppDefaults.domain(isDebugBuild: false, isRunningTests: true, bundlePath: cloneA), .app)
    }

    /// Written out: a name that changed from run to run would leave a file in Preferences for each.
    func testOnePathIsOneNameAndTwoPathsAreTwo() {
        XCTAssertEqual(AppDefaults.suiteName(forHostAt: cloneA), "com.usagetracker.test-host.5dfe437a3f2e3931")
        XCTAssertEqual(AppDefaults.suiteName(forHostAt: cloneB), "com.usagetracker.test-host.dfb8206e8dc9993b")
    }

    /// The host this test runs in. Nothing here writes.
    func testThisHostIsNotInTheAppsOwnPreferences() {
        let suite = AppDefaults.suiteName(forHostAt: Bundle.main.bundlePath)
        XCTAssertEqual(AppDefaults.current, .testHost(suite: suite))
        XCTAssertEqual(AppDefaults.domainName, suite)
        XCTAssertFalse(AppDefaults.store === UserDefaults.standard)
    }

    /// What a run that crashed left behind. A suite beside the host's own, which this run is using.
    func testASuiteIsEmptiedAsItIsOpened() throws {
        let suite = AppDefaults.suiteName(forHostAt: Bundle.main.bundlePath + "#AppDefaultsTests")
        let crashed = try XCTUnwrap(UserDefaults(suiteName: suite))
        crashed.set(300, forKey: "refreshIntervalSeconds")
        XCTAssertEqual(crashed.persistentDomain(forName: suite)?.count, 1)

        let next = AppDefaults.open(.testHost(suite: suite))

        XCTAssertNil(next.object(forKey: "refreshIntervalSeconds"))
        XCTAssertEqual(next.persistentDomain(forName: suite)?.count ?? 0, 0)
    }
}
