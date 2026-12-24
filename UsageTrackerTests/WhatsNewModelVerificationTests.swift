import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F9, the cards' controls: what the window has read reaches the card it
/// draws, and an older read never replaces a newer one. Every effect is injected: no hook is written,
/// no file of Claude Code's is read, the notification centre is not asked. The app's preferences domain
/// is snapshotted and handed back through `AppDomainRestore`.
final class WhatsNewModelVerificationTests: XCTestCase {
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

    /// Reads of the hooks that land when the test says so, in any order.
    @MainActor private final class Mac {
        private var waiting: [CheckedContinuation<ClaudeHooksInstall, Never>] = []
        var holdsReads = false
        var install = ClaudeHooksInstall(status: .installed, tier: .errors)
        var failure: (any Error)?
        var access = NotificationAccess.allowed

        func model() -> WhatsNewModel {
            let still = WhatsNewSwitch(isOn: { false }, set: { _ in })
            return WhatsNewModel(effects: WhatsNewEffects(
                limitAlerts: still, answerKeys: still, heatGuard: still,
                updateHooks: { if let failure = self.failure { throw failure } },
                readHooks: {
                    guard self.holdsReads else { return self.install }
                    return await withCheckedContinuation { self.waiting.append($0) }
                },
                readAccess: { self.access }
            ))
        }

        func haveBegun(_ count: Int) async {
            while waiting.count < count { await Task.yield() }
        }

        func land(_ index: Int, _ tier: ClaudeHookTier) {
            waiting[index].resume(returning: ClaudeHooksInstall(status: .installed, tier: tier))
        }
    }

    /// The window's own loop and the read on coming back to the front can be out at once, with no press.
    @MainActor func testAnOlderReadThatLandsAfterANewerOneDoesNotReplaceIt() async {
        let mac = Mac()
        mac.holdsReads = true
        let model = mac.model()
        let older = Task { await model.refresh() }
        await mac.haveBegun(1)
        let newer = Task { await model.refresh() }
        await mac.haveBegun(2)
        mac.land(1, .full)
        await newer.value
        XCTAssertEqual(model.hooks?.tier, .full)
        mac.land(0, .base)
        await older.value
        XCTAssertEqual(model.hooks?.tier, .full, "it was read before the one already shown")
    }

    /// The view draws each card from `WhatsNewFacts(settings:model:allowedHooks:refusals:)`.
    @MainActor func testWhatTheWindowReadAndWhatTheButtonDidReachTheCard() async {
        let settings = SettingsStore.shared
        settings.notificationsEnabled = true
        settings.resetAlertsEnabled = true
        let mac = Mac()
        mac.access = .denied
        let model = mac.model()
        let newest = ClaudeHookAllowance(copies: [
            ClaudeHookAllowance.Copy(place: "in the Claude app", version: ClaudeVersion("2.1.335"))
        ])
        func card(_ control: WhatsNewControl) -> WhatsNewControlState {
            WhatsNewControlRules.state(
                control, WhatsNewFacts(settings: settings, model: model, allowedHooks: newest, refusals: [:])
            )
        }
        let button = WhatsNewControlState.Shape.button(title: WhatsNewCopy.updateHooksButton, isBusy: false)

        XCTAssertNil(card(.updateHooks).shape, "nothing read yet")
        XCTAssertNil(card(.limitAlerts).note, "nothing read yet")
        await model.refresh()
        XCTAssertEqual(card(.updateHooks).shape, button, "older than this Claude Code may get")
        XCTAssertEqual(
            card(.limitAlerts).note?.text, "macOS blocks Brioche's notifications: see Settings › Notifications."
        )

        let unreadable = SettingsFile.Error.unparsable(URL(fileURLWithPath: "/tmp/settings.json"))
        mac.failure = unreadable
        await model.press(.updateHooks)
        XCTAssertEqual(card(.updateHooks).error, IntegrationsSettingsCopy.failure(unreadable))
        XCTAssertEqual(card(.updateHooks).shape, button, "and can be pressed again")

        mac.failure = nil
        mac.install = ClaudeHooksInstall(status: .installed, tier: .full)
        await model.press(.updateHooks)
        XCTAssertNil(card(.updateHooks).error)
        XCTAssertNil(card(.updateHooks).shape)
        XCTAssertEqual(card(.updateHooks).note?.text, WhatsNewCopy.hooksUpdated)
    }
}
