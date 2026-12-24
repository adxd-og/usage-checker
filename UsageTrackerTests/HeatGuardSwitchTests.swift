import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F9, the heat guard's card: "the switch, off, through both effects".
/// Settings › General and the card move it by this one function. The app's preferences domain is
/// snapshotted and handed back through `AppDomainRestore`.
final class HeatGuardSwitchTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)
    private var savedDomain: [String: Any]?
    private var domainName: String { Bundle.main.bundleIdentifier ?? "com.usagetracker.app" }

    override func setUp() {
        super.setUp()
        savedDomain = UserDefaults.standard.persistentDomain(forName: domainName)
    }

    override func tearDown() {
        AppDomainRestore.restore(savedDomain, domainName: domainName)
        super.tearDown()
    }

    @MainActor private func makeModel(_ helper: KeepAwakeFakeHelper) -> KeepAwakeModel {
        KeepAwakeModel.live(
            client: KeepAwakeClient(dependencies: helper.dependencies()),
            settings: SettingsStore.shared,
            processInfo: KeepAwakeStubProcessInfo(.nominal)
        )
    }

    /// The helper is sent the setting as it reads, so the setting comes first, and at once: a
    /// switch that waited for the helper would flick back.
    @MainActor func testTheSettingIsWrittenAtOnceAndAnArmedHelperIsTold() async {
        let settings = SettingsStore.shared
        settings.keepAwakeThermalGuardEnabled = false
        let switches = KeepAwakeHeldSwitches(floor: true, guardOn: false)
        let helper = switches.helper(armedUntil: t0 + 7_200)
        let model = makeModel(helper)
        await model.refresh(now: t0)
        XCTAssertEqual(helper.requests, [.state])

        let on = t0 + 60
        let told = HeatGuardSwitch.set(true, settings: settings) { await model.thermalGuardChanged(now: on) }
        XCTAssertTrue(settings.keepAwakeThermalGuardEnabled)
        await told.value
        XCTAssertEqual(helper.requests, [.state, .setThermalGuard(enabled: true)])
        XCTAssertTrue(switches.guardOn)

        let off = t0 + 120
        await HeatGuardSwitch.set(false, settings: settings) { await model.thermalGuardChanged(now: off) }.value
        XCTAssertFalse(settings.keepAwakeThermalGuardEnabled)
        XCTAssertFalse(switches.guardOn)
    }

    @MainActor func testWithKeepAwakeOffItIsOnlyASetting() async {
        let settings = SettingsStore.shared
        settings.keepAwakeThermalGuardEnabled = false
        let helper = KeepAwakeFakeHelper(statuses: [.enabled])
        let model = makeModel(helper)
        let now = t0
        await HeatGuardSwitch.set(true, settings: settings) { await model.thermalGuardChanged(now: now) }.value
        XCTAssertTrue(settings.keepAwakeThermalGuardEnabled)
        XCTAssertEqual(helper.requests, [])
    }
}
