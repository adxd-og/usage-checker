import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F9: "a switch bound to the setting through the same effects Settings
/// uses, or one button". Every effect is injected: no hook is written, no helper asked, no key taken.
/// The app's preferences domain is snapshotted and handed back through `AppDomainRestore`.
final class WhatsNewModelTests: XCTestCase {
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

    @MainActor private final class Fakes {
        var calls: [String] = []
        var isOn: [WhatsNewControl: Bool] = [:]
        var failure: (any Error)?
        /// What each read of the hooks answers; the last one for good.
        var installs = [ClaudeHooksInstall(status: .installed, tier: .base)]
        var access = NotificationAccess.allowed
        /// Set, the hooks are read when the test says so.
        var held: HeldReads?
        /// The hooks as they stood at each pause between two reads.
        var pauses: [ClaudeHooksInstall?] = []
        /// The window's own task, which its close cancels.
        var window: Task<Void, Never>?

        private func toggle(_ control: WhatsNewControl) -> WhatsNewSwitch {
            WhatsNewSwitch(
                isOn: { self.isOn[control] ?? false },
                set: { isOn in
                    self.isOn[control] = isOn
                    self.calls.append("\(control.rawValue) \(isOn)")
                }
            )
        }

        func makeModel() -> WhatsNewModel {
            WhatsNewModel(effects: WhatsNewEffects(
                limitAlerts: toggle(.limitAlerts),
                answerKeys: toggle(.answerKeys),
                heatGuard: toggle(.heatGuard),
                updateHooks: {
                    self.calls.append("updateHooks")
                    if let failure = self.failure { throw failure }
                },
                readHooks: {
                    if let held = self.held { return await held.read() }
                    return self.installs.count > 1 ? self.installs.removeFirst() : self.installs[0]
                },
                readAccess: { self.access }
            ))
        }
    }

    /// Reads of the hooks that land when the test says so, in any order.
    @MainActor private final class HeldReads {
        private var waiting: [CheckedContinuation<ClaudeHooksInstall, Never>] = []

        func read() async -> ClaudeHooksInstall {
            await withCheckedContinuation { waiting.append($0) }
        }

        func haveBegun(_ count: Int) async {
            while waiting.count < count { await Task.yield() }
        }

        /// `index`: in the order they began.
        func land(_ index: Int, _ tier: ClaudeHookTier) {
            waiting[index].resume(returning: ClaudeHooksInstall(status: .installed, tier: tier))
        }
    }

    /// What the injected helper was told, as the setting read when the call went out.
    @MainActor private final class Told {
        var settings: [Bool] = []
        var next: XCTestExpectation?
    }

    @MainActor func testEachControlHasItsOwnEffectAndNoOther() async throws {
        let fakes = Fakes()
        let model = fakes.makeModel()
        for control in [WhatsNewControl.limitAlerts, .answerKeys, .heatGuard] {
            fakes.calls = []
            let toggle = try XCTUnwrap(model.binding(control))
            toggle.wrappedValue = true
            XCTAssertEqual(fakes.calls, ["\(control.rawValue) true"])
            XCTAssertTrue(toggle.wrappedValue)
            fakes.isOn[control] = false
            XCTAssertFalse(toggle.wrappedValue, "read each time: it was moved in Settings")
        }
        XCTAssertNil(model.binding(.updateHooks), "a button is no switch")
        fakes.calls = []
        for control in WhatsNewControl.allCases where control != .updateHooks { await model.press(control) }
        XCTAssertEqual(fakes.calls, [], "and a switch no button")
        await model.press(.updateHooks)
        XCTAssertEqual(fakes.calls, ["updateHooks"])
    }

    @MainActor func testTheButtonUpdatesTheHooksAndReadsThemAgain() async {
        let fakes = Fakes()
        let newer = ClaudeHooksInstall(status: .installed, tier: .full)
        fakes.installs = [ClaudeHooksInstall(status: .installed, tier: .base), newer]
        fakes.access = .denied
        let model = fakes.makeModel()
        XCTAssertNil(model.hooks)
        await model.refresh()
        XCTAssertEqual(model.hooks?.tier, .base)
        XCTAssertEqual(model.access, .denied)
        XCTAssertFalse(model.hooksWereUpdated)
        await model.press(.updateHooks)
        XCTAssertEqual(model.hooks, newer)
        XCTAssertTrue(model.hooksWereUpdated)
        XCTAssertNil(model.hooksError)
    }

    @MainActor func testAFailedUpdateSaysWhyUntilOneWorks() async {
        let fakes = Fakes()
        let unreadable = SettingsFile.Error.unparsable(URL(fileURLWithPath: "/tmp/settings.json"))
        fakes.failure = unreadable
        let model = fakes.makeModel()
        await model.press(.updateHooks)
        XCTAssertEqual(model.hooksError, IntegrationsSettingsCopy.failure(unreadable))
        XCTAssertFalse(model.hooksWereUpdated)
        fakes.failure = nil
        await model.press(.updateHooks)
        XCTAssertNil(model.hooksError)
        XCTAssertTrue(model.hooksWereUpdated)
    }

    /// As the hooks' row in Settings: the button waits for the read after its action.
    @MainActor func testTheButtonIsBusyFromItsPressUntilTheNextReadLands() async {
        let fakes = Fakes()
        let reads = HeldReads()
        fakes.held = reads
        let model = fakes.makeModel()
        func isBusy() -> Bool {
            let facts = WhatsNewFacts(settings: .shared, model: model, allowedHooks: .unknown, refusals: [:])
            XCTAssertEqual(facts.hooksAreUpdating, model.isUpdatingHooks, "what the card is drawn from")
            return model.isUpdatingHooks
        }
        XCTAssertFalse(isBusy())
        let press = Task { await model.press(.updateHooks) }
        await reads.haveBegun(1)
        XCTAssertTrue(isBusy())
        await model.press(.updateHooks)
        XCTAssertEqual(fakes.calls, ["updateHooks"], "a second press writes nothing")
        reads.land(0, .full)
        await press.value
        XCTAssertFalse(isBusy())
        XCTAssertEqual(model.hooks?.tier, .full)
    }

    /// It read the file before the update wrote it: taken, it would bring the button back.
    @MainActor func testAReadThatBeganBeforeThePressIsDropped() async {
        let fakes = Fakes()
        let reads = HeldReads()
        fakes.held = reads
        let model = fakes.makeModel()
        let refresh = Task { await model.refresh() }
        await reads.haveBegun(1)
        let press = Task { await model.press(.updateHooks) }
        await reads.haveBegun(2)
        reads.land(0, .base)
        await refresh.value
        XCTAssertNil(model.hooks)
        XCTAssertTrue(model.isUpdatingHooks, "the read after the press is still out")
        reads.land(1, .full)
        await press.value
        XCTAssertEqual(model.hooks?.tier, .full)
        XCTAssertFalse(model.isUpdatingHooks)
    }

    /// Hooks updated in Settings, and notifications blocked in System Settings, while the window is up.
    @MainActor func testTheCardsAreReadAgainUntilTheWindowCloses() async {
        let fakes = Fakes()
        let older = ClaudeHooksInstall(status: .installed, tier: .base)
        let newer = ClaudeHooksInstall(status: .installed, tier: .full)
        fakes.installs = [older, newer]
        let model = fakes.makeModel()
        fakes.window = Task {
            await model.follow {
                fakes.pauses.append(model.hooks)
                fakes.access = .denied
                if fakes.pauses.count == 2 { fakes.window?.cancel() }
            }
        }
        await fakes.window?.value
        XCTAssertEqual(fakes.pauses, [older, newer])
        XCTAssertEqual(model.access, .denied)
    }

    /// The live switches, over the app's own store: each moves its setting and no other, and shows
    /// what the store has, whoever moved it.
    @MainActor func testALiveSwitchReadsAndWritesItsSetting() {
        let settings = SettingsStore.shared
        // Published, so it is in memory too and the domain's restore alone would not put it back.
        let keys = settings.answerHotkeysEnabled
        defer { settings.answerHotkeysEnabled = keys }
        settings.notificationsEnabled = true
        settings.agentsAnswerPermissions = false
        settings.resetAlertsEnabled = true
        settings.answerHotkeysEnabled = false
        settings.keepAwakeThermalGuardEnabled = false
        let model = WhatsNewModel(effects: .live(settings: settings, tellHelper: {}))
        func shown() -> [Bool?] {
            [WhatsNewControl.limitAlerts, .answerKeys, .heatGuard].map { model.binding($0)?.wrappedValue }
        }
        func facts() -> WhatsNewFacts {
            WhatsNewFacts(
                settings: settings, model: model, allowedHooks: .unknown, refusals: [.deny: Hotkey.takenStatus]
            )
        }
        var expected = WhatsNewFacts(requestsAreHeld: false, refusals: [.deny: Hotkey.takenStatus])
        XCTAssertEqual(shown(), [true, false, false])
        XCTAssertEqual(facts(), expected)
        model.binding(.limitAlerts)?.wrappedValue = false
        expected.limitAlerts = false
        XCTAssertEqual(shown(), [false, false, false])
        XCTAssertEqual(facts(), expected)
        model.binding(.answerKeys)?.wrappedValue = true
        expected.answerKeys = true
        XCTAssertEqual(shown(), [false, true, false])
        XCTAssertEqual(facts(), expected)
        model.binding(.heatGuard)?.wrappedValue = true
        XCTAssertEqual(shown(), [false, true, true])
        settings.resetAlertsEnabled = true
        settings.notificationsEnabled = false
        expected.limitAlerts = true
        expected.offersTiming = false
        XCTAssertEqual(shown(), [true, true, true], "moved in Settings")
        XCTAssertEqual(facts(), expected)
    }

    /// "through both effects": the setting at once, then the helper, which is sent the setting as it
    /// reads. Off as well as on.
    @MainActor func testTheHeatGuardsCardWritesTheSettingAndThenTellsTheHelper() async throws {
        let settings = SettingsStore.shared
        settings.keepAwakeThermalGuardEnabled = false
        let told = Told()
        let model = WhatsNewModel(effects: .live(settings: settings, tellHelper: {
            told.settings.append(settings.keepAwakeThermalGuardEnabled)
            told.next?.fulfill()
        }))
        let heatGuard = try XCTUnwrap(model.binding(.heatGuard))
        var expected: [Bool] = []
        for isOn in [true, false] {
            let helper = expectation(description: "the helper is told: \(isOn)")
            told.next = helper
            heatGuard.wrappedValue = isOn
            XCTAssertEqual(settings.keepAwakeThermalGuardEnabled, isOn, "at once")
            XCTAssertEqual(told.settings, expected, "the helper has not been told yet")
            await fulfillment(of: [helper], timeout: 5)
            expected.append(isOn)
            XCTAssertEqual(told.settings, expected)
        }
    }
}
