import Combine
import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P8, line 77 (a setting reads its key at every get), with the
/// session's ruling F1 (it says when the key changes past its property, before and after the app's own
/// write; a domain replaced whole is told to nobody and is still read at the next get) and the spec's
/// "no wire or file format changes". The test host's preferences are snapshotted and handed back
/// through `AppDomainRestore`, which also does the replacing of the whole domain here: it stops a host
/// that does not have preferences of its own before anything is written.
final class StoredSettingVerificationTests: XCTestCase {
    private var saved: [String: Any]?
    private let key = "StoredSettingVerificationTests"

    override func setUp() {
        super.setUp()
        saved = AppDomainRestore.snapshot()
    }

    override func tearDown() {
        AppDomainRestore.restore(saved)
        super.tearDown()
    }

    @MainActor
    func testAChangeFromOutsideIsStillAnnouncedAfterTheAppHasWrittenTheSettingItself() {
        let settings = SettingsStore.shared
        let store = AppDefaults.store
        settings.refreshIntervalSeconds = 300
        var heard = 0
        let listening = settings.objectWillChange.sink { heard += 1 }
        defer { listening.cancel() }

        store.set(30, forKey: "refreshIntervalSeconds")
        XCTAssertEqual(heard, 1, "written past the property")
        XCTAssertEqual(settings.refreshIntervalSeconds, 30)

        store.removeObject(forKey: "refreshIntervalSeconds")
        XCTAssertEqual(heard, 2, "removed")
        XCTAssertEqual(settings.refreshIntervalSeconds, SettingsStore.Defaults.refreshIntervalSeconds)
    }

    /// An installed 4.4.0 and this build read each other's files: a Bool stays a Bool, a number stays
    /// the kind of number it was, a choice its raw string.
    @MainActor
    func testEveryKindIsKeptOnDiskInTheTypeAppStorageKeptItIn() throws {
        let store = AppDefaults.store
        func kept() throws -> String {
            let value = try XCTUnwrap(store.object(forKey: key))
            let number = (value as? NSNumber).map { String(cString: $0.objCType) } ?? "not a number"
            return "type \(CFGetTypeID(value as CFTypeRef)), \(number), \(value)"
        }
        func assertKeptAlike<Value: StoredSettingValue>(
            _ byDefault: Value, _ written: Value, _ theirs: AppStorage<Value>, line: UInt = #line
        ) throws {
            store.removeObject(forKey: key)
            theirs.wrappedValue = written
            let before = try kept()
            store.removeObject(forKey: key)
            StoredSetting(wrappedValue: byDefault, key).wrappedValue = written
            XCTAssertEqual(try kept(), before, "\(Value.self)", line: line)
        }

        try assertKeptAlike(false, true, AppStorage(wrappedValue: false, key, store: store))
        try assertKeptAlike(true, false, AppStorage(wrappedValue: true, key, store: store))
        try assertKeptAlike(60, 300, AppStorage(wrappedValue: 60, key, store: store))
        try assertKeptAlike(0.0, 250.0, AppStorage(wrappedValue: 0.0, key, store: store))
        try assertKeptAlike("", "250", AppStorage(wrappedValue: "", key, store: store))
        try assertKeptAlike(
            MenuBarNumberMode.auto, .never, AppStorage(wrappedValue: MenuBarNumberMode.auto, key, store: store)
        )
    }

    @MainActor
    func testADomainReplacedWholeInsideTheProcessIsReadAtTheNextGet() {
        let settings = SettingsStore.shared
        settings.refreshIntervalSeconds = 300
        settings.menuBarNumberMode = .never
        var domain = AppDomainRestore.snapshot() ?? [:]
        domain["refreshIntervalSeconds"] = 120
        domain["menuBarNumberMode"] = "always"

        AppDomainRestore.restore(domain)
        XCTAssertEqual(settings.refreshIntervalSeconds, 120)
        XCTAssertEqual(settings.menuBarNumberMode, .always)

        AppDomainRestore.restore(nil)
        XCTAssertEqual(settings.refreshIntervalSeconds, SettingsStore.Defaults.refreshIntervalSeconds)
        XCTAssertEqual(settings.menuBarNumberMode, SettingsStore.Defaults.menuBarNumberMode)
    }
}
