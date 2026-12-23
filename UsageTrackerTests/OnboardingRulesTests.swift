import SwiftUI
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O13 and S16: which buttons a page of the tour has and which keys
/// press them.
final class OnboardingRulesTests: XCTestCase {
    func testEveryPageButTheLastOffersSkip() {
        XCTAssertEqual(OnboardingPage.allCases.filter(OnboardingRules.showsSkip), [.welcome, .permissions, .agents, .pet])
    }

    func testEveryPageButTheFirstOffersBack() {
        XCTAssertEqual(OnboardingPage.allCases.filter(OnboardingRules.showsBack), [.permissions, .agents, .pet, .ready])
    }

    /// `.keyboardShortcut(.return)` means ⌘Return: plain Return did nothing.
    func testReturnGoesForwardAndEscSkipsWithoutAModifier() {
        XCTAssertEqual(OnboardingRules.forwardShortcut, .defaultAction)
        XCTAssertTrue(OnboardingRules.forwardShortcut.modifiers.isEmpty)
        XCTAssertEqual(OnboardingRules.skipShortcut, .cancelAction)
        XCTAssertTrue(OnboardingRules.skipShortcut.modifiers.isEmpty)
    }

    // MARK: - Launch at login on the last page (§ U3, O14)

    /// macOS's side of the login item; a test appends the tour's close to the same steps.
    @MainActor private final class Login {
        var status: LoginItemStatus
        var afterRegister: LoginItemStatus = .enabled
        var refuses = false
        var steps: [String] = []

        init(_ status: LoginItemStatus) { self.status = status }

        func model() -> LoginItemModel {
            LoginItemModel(client: LoginItemClient(
                status: { self.status },
                register: {
                    self.steps.append("register")
                    if self.refuses { throw CocoaError(.userCancelled) }
                    self.status = self.afterRegister
                },
                unregister: {
                    self.steps.append("unregister")
                    self.status = .notRegistered
                },
                openSystemSettings: {}
            ))
        }
    }

    /// "Applied when the tour finishes", and before the window is gone.
    @MainActor func testStartTrackingAppliesTheSwitchThenClosesTheTour() {
        let new = Login(.notRegistered)
        OnboardingRules.finish(launchAtLogin: true, loginItem: new.model(), close: { new.steps.append("close") })
        XCTAssertEqual(new.steps, ["register", "close"])

        let had = Login(.enabled)
        OnboardingRules.finish(launchAtLogin: false, loginItem: had.model(), close: { had.steps.append("close") })
        XCTAssertEqual(had.steps, ["unregister", "close"])
    }

    @MainActor func testTurnedOffThereRegistersNothing() {
        let login = Login(.notRegistered)
        let model = login.model()
        OnboardingRules.finish(launchAtLogin: false, loginItem: model, close: { login.steps.append("close") })
        XCTAssertEqual(login.steps, ["close"])
        XCTAssertNil(model.error)
    }

    /// "On by default there" the first time. A replay, and the tour a reset brings back, show the
    /// login item as it is: Return on the last page must not undo what the user chose since.
    func testLaunchAtLoginIsOnOnlyTheFirstTimeTheTourOffersIt() {
        for status: LoginItemStatus in [.enabled, .requiresApproval, .notRegistered, .notFound] {
            XCTAssertTrue(OnboardingRules.launchAtLoginDefault(status: status, offeredBefore: false), "\(status)")
            XCTAssertEqual(
                OnboardingRules.launchAtLoginDefault(status: status, offeredBefore: true),
                LoginItemRules.isOn(status), "\(status)"
            )
        }
    }

    /// The words are Settings › General's, by the same rules, so the page only has to stay.
    @MainActor func testTheLastPageStaysWhenMacOSWantsApprovalOrRefuses() {
        let waits = Login(.notRegistered)
        waits.afterRegister = .requiresApproval
        let waiting = waits.model()
        XCTAssertFalse(OnboardingRules.finish(
            launchAtLogin: true, loginItem: waiting, close: { waits.steps.append("close") }
        ))
        XCTAssertEqual(waits.steps, ["register"])
        XCTAssertEqual(LoginItemRules.note(waiting.status), "Needs approval in Login Items")

        let refuses = Login(.notRegistered)
        refuses.refuses = true
        let refused = refuses.model()
        XCTAssertFalse(OnboardingRules.finish(
            launchAtLogin: true, loginItem: refused, close: { refuses.steps.append("close") }
        ))
        XCTAssertEqual(refuses.steps, ["register"])
        XCTAssertNotNil(refused.error)

        let done = Login(.notRegistered)
        XCTAssertTrue(OnboardingRules.finish(
            launchAtLogin: true, loginItem: done.model(), close: { done.steps.append("close") }
        ))
        XCTAssertEqual(done.steps, ["register", "close"])
    }

    func testTheLastPagesButtonReadsDoneOnceStartTrackingHasActed() {
        XCTAssertEqual(OnboardingRules.lastButton(afterStart: false), "Start tracking")
        XCTAssertEqual(OnboardingRules.lastButton(afterStart: true), "Done")
    }

    /// An installed copy's login item is left as it is: the switch shows what macOS has.
    func testFromATemporaryCopyItIsOffAndThePageSaysWhy() {
        XCTAssertFalse(OnboardingRules.launchAtLoginDefault(
            status: .notRegistered, offeredBefore: false, isTemporaryCopy: true
        ))
        XCTAssertTrue(OnboardingRules.launchAtLoginDefault(
            status: .enabled, offeredBefore: false, isTemporaryCopy: true
        ))
        XCTAssertEqual(
            OnboardingCopy.temporaryCopyNote(isTemporaryCopy: true, isOn: false),
            "Off here: this copy runs from a disk image or a temporary folder. Move Brioche to Applications, then switch it on in Settings › General."
        )
        XCTAssertNil(OnboardingCopy.temporaryCopyNote(isTemporaryCopy: true, isOn: true))
        XCTAssertNil(OnboardingCopy.temporaryCopyNote(isTemporaryCopy: false, isOn: false))
    }
}
