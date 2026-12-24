import Combine
import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P8, line 77: "reads `AppDefaults.store` on every get and writes on
/// set (Bool, Int, Double, String, a String-backed enum), so a key changed from outside is seen at the
/// next read and a removed key reads its default". And it tells the store's observers, as `@AppStorage`
/// did. The test host's preferences are snapshotted and handed back through `AppDomainRestore`.
///
/// No test here starts another process to write a key: such a write reaches the store the way one past
/// the property does.
final class StoredSettingTests: XCTestCase {
    private var saved: [String: Any]?
    private let key = "StoredSettingTests"

    override func setUp() {
        super.setUp()
        saved = AppDomainRestore.snapshot()
    }

    override func tearDown() {
        AppDomainRestore.restore(saved)
        super.tearDown()
    }

    /// `StoredSetting` and SwiftUI's own wrapper, `theirs`, over the same key and default.
    @MainActor
    private func assertReadsAlike<Value: StoredSettingValue & Equatable>(
        _ byDefault: Value, _ theirs: AppStorage<Value>, stored: Any?, line: UInt = #line
    ) {
        XCTAssertEqual(
            StoredSetting(wrappedValue: byDefault, key).wrappedValue, theirs.wrappedValue,
            "\(Value.self) with \(stored.map { "\($0)" } ?? "nothing") stored", line: line
        )
    }

    /// What `read` gives each time the settings say, during `change`, that they are about to change.
    /// On the main thread they say it before `change` is over, so there is nothing to wait for.
    @MainActor
    private func heard<Value>(_ read: @escaping () -> Value, during change: () -> Void) -> [Value] {
        var values: [Value] = []
        let listening = SettingsStore.shared.objectWillChange.sink { values.append(read()) }
        change()
        listening.cancel()
        return values
    }

    /// The settings were `@AppStorage` until 4.5. What `defaults write` or an older build stored must
    /// go on meaning the same, whatever its type.
    @MainActor
    func testAStoredValueReadsAsItDidThroughAppStorage() {
        let stored: [Any?] = [
            nil, true, false, 1, 0, -3, 45.5, Int.max, "YES", "no", "true", "90", "45.5", " 7", "abc", "",
            "never", Date(timeIntervalSince1970: 0), Data([1]), ["a"], ["a": 1],
        ]
        let store = AppDefaults.store
        for value in stored {
            if let value { store.set(value, forKey: key) } else { store.removeObject(forKey: key) }
            assertReadsAlike(true, AppStorage(wrappedValue: true, key, store: store), stored: value)
            assertReadsAlike(false, AppStorage(wrappedValue: false, key, store: store), stored: value)
            assertReadsAlike(60, AppStorage(wrappedValue: 60, key, store: store), stored: value)
            assertReadsAlike(2.5, AppStorage(wrappedValue: 2.5, key, store: store), stored: value)
            assertReadsAlike("unset", AppStorage(wrappedValue: "unset", key, store: store), stored: value)
            assertReadsAlike(
                MenuBarNumberMode.always, AppStorage(wrappedValue: .always, key, store: store), stored: value
            )
        }
    }

    /// And the other way round, for a 4.4 that reads what 4.5 wrote.
    @MainActor
    func testAWrittenValueReadsBackThroughAppStorage() {
        let store = AppDefaults.store
        StoredSetting(wrappedValue: false, key).wrappedValue = true
        XCTAssertEqual(AppStorage(wrappedValue: false, key, store: store).wrappedValue, true)
        StoredSetting(wrappedValue: 60, key).wrappedValue = 300
        XCTAssertEqual(AppStorage(wrappedValue: 60, key, store: store).wrappedValue, 300)
        StoredSetting(wrappedValue: 0.0, key).wrappedValue = 12.5
        XCTAssertEqual(AppStorage(wrappedValue: 0.0, key, store: store).wrappedValue, 12.5)
        StoredSetting(wrappedValue: "", key).wrappedValue = "codex,grok"
        XCTAssertEqual(AppStorage(wrappedValue: "", key, store: store).wrappedValue, "codex,grok")
        StoredSetting(wrappedValue: MenuBarNumberMode.auto, key).wrappedValue = .never
        XCTAssertEqual(AppStorage(wrappedValue: MenuBarNumberMode.auto, key, store: store).wrappedValue, .never)
        XCTAssertEqual(store.string(forKey: key), "never", "a choice is kept as its raw value")
    }

    /// One setting of each kind, written by the app first: until 4.5 that was what stopped it seeing
    /// anybody else's change for the rest of the run.
    @MainActor
    func testASettingFollowsItsKeyAndAMissingKeyReadsTheDefault() {
        let settings = SettingsStore.shared
        let store = AppDefaults.store
        settings.notificationsEnabled = true
        settings.refreshIntervalSeconds = 300
        settings.claudeWeeklyBudgetUSD = 250
        settings.anthropicBetaHeader = "oauth-1999-01-01"
        settings.menuBarNumberMode = .never

        store.set(false, forKey: "notificationsEnabled")
        store.set(30, forKey: "refreshIntervalSeconds")
        store.set(40.5, forKey: "claudeWeeklyBudgetUSD")
        store.set("oauth-2000-01-01", forKey: "anthropicBetaHeader")
        store.set("always", forKey: "menuBarNumberMode")
        XCTAssertEqual(settings.notificationsEnabled, false)
        XCTAssertEqual(settings.refreshIntervalSeconds, 30)
        XCTAssertEqual(settings.claudeWeeklyBudgetUSD, 40.5)
        XCTAssertEqual(settings.anthropicBetaHeader, "oauth-2000-01-01")
        XCTAssertEqual(settings.menuBarNumberMode, .always)

        for key in [
            "notificationsEnabled", "refreshIntervalSeconds", "claudeWeeklyBudgetUSD", "anthropicBetaHeader",
            "menuBarNumberMode",
        ] {
            store.removeObject(forKey: key)
        }
        XCTAssertEqual(settings.notificationsEnabled, SettingsStore.Defaults.notificationsEnabled)
        XCTAssertEqual(settings.refreshIntervalSeconds, SettingsStore.Defaults.refreshIntervalSeconds)
        XCTAssertEqual(settings.claudeWeeklyBudgetUSD, SettingsStore.Defaults.claudeWeeklyBudgetUSD)
        XCTAssertEqual(settings.anthropicBetaHeader, SettingsStore.Defaults.anthropicBetaHeader)
        XCTAssertEqual(settings.menuBarNumberMode, SettingsStore.Defaults.menuBarNumberMode)
    }

    /// As `@Published` does it. The watch on the key hears the same write and says nothing more.
    @MainActor
    func testAWriteThroughAPropertyIsAnnouncedOnceAndBeforeTheValueMoves() {
        let settings = SettingsStore.shared
        settings.refreshIntervalSeconds = 60
        XCTAssertEqual(heard({ settings.refreshIntervalSeconds }) { settings.refreshIntervalSeconds = 300 }, [60])
        XCTAssertEqual(settings.refreshIntervalSeconds, 300)
    }

    /// Every setting of the store, written straight into its key and then removed.
    @MainActor
    func testAWritePastThePropertyAndARemovalAreAnnounced() {
        let store = AppDefaults.store
        let keys = Mirror(reflecting: SettingsStore.shared).children
            .compactMap { ($0.value as? any StoredSettingKey)?.key }
        let oneOfEachKind: Set = [
            "notificationsEnabled", "refreshIntervalSeconds", "claudeWeeklyBudgetUSD", "anthropicBetaHeader",
            "menuBarNumberMode",
        ]
        XCTAssertEqual(oneOfEachKind.subtracting(keys), [], "not a setting of the store that follows its key")
        for key in keys {
            store.removeObject(forKey: key)
            XCTAssertEqual(heard({ true }) { store.set(1, forKey: key) }, [true], "\(key), written")
            XCTAssertEqual(heard({ true }) { store.removeObject(forKey: key) }, [true], "\(key), removed")
        }
    }

    /// Keep awake writes on a thread of its own. The wait is for the write, never for a clock: what the
    /// write puts on the main queue is there before the end of the write is, so it is done first.
    @MainActor
    func testAWriteOnAnotherThreadIsAnnouncedOnTheMainOne() async {
        AppDefaults.store.set(30, forKey: "refreshIntervalSeconds")
        var onMain: [Bool] = []
        let listening = SettingsStore.shared.objectWillChange.sink { onMain.append(Thread.isMainThread) }
        await Task.detached { AppDefaults.store.set(45, forKey: "refreshIntervalSeconds") }.value
        listening.cancel()
        XCTAssertEqual(onMain, [true])
    }

    /// "The … `@Published` settings stay read at launch": the switches a person flips in Settings. Two of
    /// them give a key pressed in any app the power to answer a request, and nothing outside the app
    /// turns that on under a running one.
    @MainActor
    func testAPublishedSettingIsNotMovedFromOutsideWhileTheAppRuns() {
        let settings = SettingsStore.shared
        settings.resetToDefaults()
        let keys = [
            SettingsStore.showsRemainingKey, SettingsStore.answerHotkeysEnabledKey, SettingsStore.islandHotkeyEnabledKey,
        ]
        let fromOutside = heard({ settings.showsRemaining }) {
            for key in keys { AppDefaults.store.set(true, forKey: key) }
        }
        XCTAssertEqual(fromOutside, [], "nothing moved, so nothing is announced")
        XCTAssertEqual(
            [settings.showsRemaining, settings.answerHotkeysEnabled, settings.islandHotkeyEnabled], [false, false, false]
        )
        XCTAssertEqual(heard({ settings.showsRemaining }) { settings.showsRemaining = true }, [false], "flipped in Settings")
    }
}
