import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O14 and O15, with the session's ruling 5 on the plan: "a replay
/// and the tour after Reset show the login item's present state", and the reset dialog's own
/// promise that Launch at login stays as it is.
///
/// Writes the host app's real preferences domain, so the whole domain is captured before each
/// test and put back afterwards.
final class LaunchAtLoginResetVerificationTests: XCTestCase {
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

    /// 4.4.0 finished the tour and knew nothing of the offer's mark: an updated Mac has
    /// `hasSeenOnboarding` and no `launchAtLoginOffered`. The user had no login item. Reset all
    /// settings brings the tour back; its switch must not be on, or Return on the last page adds
    /// Brioche to the login items the dialog promised to leave alone.
    @MainActor
    func testTheTourAfterResetOnAnUpdatedMacShowsTheLoginItemAsItIs() {
        let settings = SettingsStore.shared
        // Through the property first: the store does not see a key removed behind it, and a mark
        // an earlier test left there would pass this one whatever the reset did.
        settings.launchAtLoginOffered = false
        UserDefaults.standard.set(true, forKey: "hasSeenOnboarding")
        UserDefaults.standard.removeObject(forKey: SettingsStore.launchAtLoginOfferedKey)

        settings.resetToDefaults()

        XCTAssertFalse(settings.hasSeenOnboarding, "the reset brings the tour back")
        XCTAssertFalse(
            OnboardingRules.launchAtLoginDefault(
                status: .notRegistered, offeredBefore: settings.launchAtLoginOffered
            ),
            "the tour after a reset switched on a login item the user did not have"
        )
    }
}

/// § U3, O14: "After any toggle the status is read back; [...] and the switch shows the real
/// state", with ruling 5(b): where Start tracking's registration fails, the last page stays.
final class LaunchAtLoginReadBackVerificationTests: XCTestCase {
    /// `register` returns without an error and macOS still has no item.
    @MainActor
    func testARegistrationThatLeavesNoItemBehindIsSaidAndKeepsTheTourOpen() {
        for unchanged: LoginItemStatus in [.notRegistered, .notFound] {
            var registered = 0
            let model = LoginItemModel(client: LoginItemClient(
                status: { unchanged },
                register: { registered += 1 },
                unregister: {},
                openSystemSettings: {}
            ))
            var closed = false

            let finished = OnboardingRules.finish(launchAtLogin: true, loginItem: model, close: { closed = true })

            XCTAssertEqual(registered, 1, "\(unchanged)")
            XCTAssertFalse(finished, "\(unchanged)")
            XCTAssertFalse(closed, "\(unchanged)")
            XCTAssertFalse(model.isOn, "the switch shows what macOS has: \(unchanged)")
            XCTAssertEqual(model.error, "macOS did not change it.", "\(unchanged)")
        }
    }
}
