import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P8, line 76: "a write through `SettingsStore.shared` in the host
/// leaves the real domain unchanged".
///
/// Each test puts a value into the host's own store and asks the code under test to read it before it
/// writes through it. Code that goes round `AppDefaults` does not see it, and the test ends there: a
/// red run leaves the installed app's preferences as they were. Code that read through `AppDefaults`
/// and wrote round it would leave one value there, so a test here writes only what costs nothing
/// astray: a mark, whether the menu bar shows a number, or a view's choice, never what a request, an
/// alert, the helper or money is made from, and only a value the app itself could have stored.
///
/// The app's own preferences are only ever read, and only under the key the test writes, since the
/// installed app may be running and writes keys of its own.
final class AppDefaultsHostTests: XCTestCase {
    private var saved: [String: Any]?

    override func setUp() {
        super.setUp()
        saved = AppDomainRestore.snapshot()
    }

    override func tearDown() {
        AppDomainRestore.restore(saved)
        super.tearDown()
    }

    /// Two of the values the app stores under a key. The first goes into the host's store: it is
    /// neither what the code reads where nothing is stored nor what the app's own preferences hold,
    /// so only code that reads the host's store sees it. The second is written through the code: it
    /// is not what the app's own preferences hold, so it would show there.
    private func values(
        _ all: [String], besides standard: String? = nil, and own: NSObject?
    ) throws -> (planted: String, written: String) {
        let own = own as? String
        let planted = try XCTUnwrap(all.first { $0 != standard && $0 != own })
        return (planted, try XCTUnwrap(all.first { $0 != planted && $0 != own }))
    }

    /// The version whose What's new a Debug copy showed last (`WhatsNewRules.markKey`).
    @MainActor
    func testAWriteThroughTheSettingsStoreLeavesTheAppsOwnPreferencesAlone() throws {
        let settings = SettingsStore.shared
        let key = SettingsStore.whatsNewSeenVersionKey
        let own = AppDomainRestore.appsOwnValue(key)
        let (planted, written) = try values(["4.2.0", "4.3.0", "4.4.0"], and: own)
        AppDefaults.store.set(planted, forKey: key)
        guard settings.whatsNewSeenVersion == planted else {
            return XCTFail("the settings do not read the host's store")
        }

        settings.whatsNewSeenVersion = written

        XCTAssertEqual(AppDefaults.store.string(forKey: key), written)
        XCTAssertEqual(AppDomainRestore.appsOwnValue(key), own, "the app's own preferences changed")
    }

    /// The way every other setting is written (`StoredSetting`): whether a number stands beside the
    /// menu bar's icon.
    @MainActor
    func testASettingWrittenThroughItsPropertyLeavesTheAppsOwnPreferencesAlone() throws {
        let settings = SettingsStore.shared
        let key = "menuBarNumberMode"
        let own = AppDomainRestore.appsOwnValue(key)
        let (planted, written) = try values(
            MenuBarNumberMode.allCases.map(\.rawValue), besides: SettingsStore.Defaults.menuBarNumberMode.rawValue,
            and: own
        )
        AppDefaults.store.set(planted, forKey: key)
        guard settings.menuBarNumberMode.rawValue == planted else {
            return XCTFail("the setting does not read the host's store")
        }

        settings.menuBarNumberMode = try XCTUnwrap(MenuBarNumberMode(rawValue: written))

        XCTAssertEqual(AppDefaults.store.string(forKey: key), written)
        XCTAssertEqual(AppDomainRestore.appsOwnValue(key), own, "the app's own preferences changed")
    }

    /// The tab the Dashboard was left on, by a view's own `@AppStorage`: the declaration itself, taken
    /// out of the Agents tab, which is made and never hosted.
    @MainActor
    func testAViewsOwnChoiceLeavesTheAppsOwnPreferencesAlone() throws {
        let key = DashboardTab.storageKey
        let own = AppDomainRestore.appsOwnValue(key)
        let (planted, written) = try values(
            DashboardTab.allCases.map(\.rawValue), besides: DashboardTab.overview.rawValue, and: own
        )
        AppDefaults.store.set(planted, forKey: key)
        let view = AgentsHistoryView(
            dashboard: .shared, monitor: AgentResourceMonitor(),
            historyURL: FileManager.default.temporaryDirectory.appendingPathComponent("AppDefaultsHostTests")
        )
        let tab = try XCTUnwrap(Mirror(reflecting: view).descendant("_storedTab") as? AppStorage<String>)
        guard tab.wrappedValue == planted else {
            return XCTFail("the view does not read the host's store")
        }

        tab.wrappedValue = written

        XCTAssertEqual(AppDefaults.store.string(forKey: key), written)
        XCTAssertEqual(AppDomainRestore.appsOwnValue(key), own, "the app's own preferences changed")
    }
}
