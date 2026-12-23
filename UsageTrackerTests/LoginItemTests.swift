import ServiceManagement
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O14: after any toggle the status is read back; when macOS wants
/// approval the row says so with a button, and the switch shows whether Brioche is registered. The
/// switch kept what was clicked, and a failure went to the log.
final class LoginItemTests: XCTestCase {
    private struct Refused: LocalizedError {
        var errorDescription: String? { "Operation not permitted" }
    }

    /// macOS's side: the status it holds and what a register leaves behind.
    @MainActor private final class Items {
        var status: LoginItemStatus
        var afterRegister: LoginItemStatus = .enabled
        var refuses = false
        var calls: [String] = []

        init(_ status: LoginItemStatus) { self.status = status }

        func model() -> LoginItemModel {
            LoginItemModel(client: LoginItemClient(
                status: { self.status },
                register: {
                    self.calls.append("register")
                    if self.refuses { throw Refused() }
                    self.status = self.afterRegister
                },
                unregister: {
                    self.calls.append("unregister")
                    if self.refuses { throw Refused() }
                    self.status = .notRegistered
                },
                openSystemSettings: { self.calls.append("settings") }
            ))
        }
    }

    // MARK: - Rules

    /// Registered is on; the approval macOS still wants is the note's to say.
    func testAnItemWaitingForApprovalReadsOnToo() {
        XCTAssertTrue(LoginItemRules.isOn(.enabled))
        XCTAssertTrue(LoginItemRules.isOn(.requiresApproval))
        XCTAssertFalse(LoginItemRules.isOn(.notRegistered))
        XCTAssertFalse(LoginItemRules.isOn(.notFound))
    }

    func testWhatAToggleAsksOfMacOS() {
        XCTAssertEqual(LoginItemRules.change(status: .notRegistered, wantsOn: true), .register)
        XCTAssertEqual(LoginItemRules.change(status: .notFound, wantsOn: true), .register, "what a copy never registered answers")
        XCTAssertEqual(LoginItemRules.change(status: .enabled, wantsOn: true), .nothing)
        XCTAssertEqual(LoginItemRules.change(status: .requiresApproval, wantsOn: true), .nothing, "it waits for the user, not for us")
        XCTAssertEqual(LoginItemRules.change(status: .enabled, wantsOn: false), .unregister)
        XCTAssertEqual(LoginItemRules.change(status: .requiresApproval, wantsOn: false), .unregister)
        XCTAssertEqual(LoginItemRules.change(status: .notRegistered, wantsOn: false), .nothing)
        XCTAssertEqual(LoginItemRules.change(status: .notFound, wantsOn: false), .nothing)
    }

    func testTheRowsWords() {
        XCTAssertEqual(LoginItemRules.note(.requiresApproval), "Needs approval in Login Items")
        XCTAssertNil(LoginItemRules.note(.enabled))
        XCTAssertNil(LoginItemRules.note(.notRegistered))
        XCTAssertNil(LoginItemRules.note(.notFound))
        XCTAssertEqual(LoginItemCopy.openButton, "Open Login Items")
        XCTAssertEqual(LoginItemCopy.failure("Operation not permitted"), "macOS did not change it: Operation not permitted")
        XCTAssertEqual(LoginItemCopy.failure(nil), "macOS did not change it.")
    }

    func testMacOSsStatusesAreAllKnown() {
        XCTAssertEqual(LoginItemStatus(SMAppService.Status.enabled), .enabled)
        XCTAssertEqual(LoginItemStatus(SMAppService.Status.requiresApproval), .requiresApproval)
        XCTAssertEqual(LoginItemStatus(SMAppService.Status.notRegistered), .notRegistered)
        XCTAssertEqual(LoginItemStatus(SMAppService.Status.notFound), .notFound)
    }

    /// A login item registered from either is a path that is gone after the eject or the restart.
    func testACopyOnADiskImageOrInATemporaryFolderIsTemporary() {
        XCTAssertTrue(LoginItemRules.isTemporaryCopy(bundlePath: "/Volumes/Brioche/Brioche.app"))
        XCTAssertTrue(LoginItemRules.isTemporaryCopy(
            bundlePath: "/private/var/folders/ab/cd/T/AppTranslocation/1B2C/d/Brioche.app"
        ), "where macOS runs a quarantined copy nobody moved")
        XCTAssertFalse(LoginItemRules.isTemporaryCopy(bundlePath: "/Applications/Brioche.app"))
        XCTAssertFalse(LoginItemRules.isTemporaryCopy(bundlePath: "/opt/Volumes/Brioche.app"))
    }

    // MARK: - The model

    @MainActor func testTurningItOnReadsTheStatusBack() {
        let items = Items(.notRegistered)
        let model = items.model()
        model.set(true)
        XCTAssertEqual(items.calls, ["register"])
        XCTAssertTrue(model.isOn)
        XCTAssertNil(model.error)
    }

    @MainActor func testAnItemMacOSWantsApprovedReadsOnWithItsNoteAndTurnsOff() {
        let items = Items(.notRegistered)
        items.afterRegister = .requiresApproval
        let model = items.model()
        model.set(true)
        XCTAssertTrue(model.isOn)
        XCTAssertEqual(LoginItemRules.note(model.status), "Needs approval in Login Items")
        XCTAssertNil(model.error, "the note says it")
        model.openSystemSettings()

        model.set(false)
        XCTAssertFalse(model.isOn)
        XCTAssertNil(LoginItemRules.note(model.status))
        XCTAssertNil(model.error)
        XCTAssertEqual(items.calls, ["register", "settings", "unregister"])
    }

    @MainActor func testARefusalLeavesTheSwitchWhereItWasAndSaysWhy() {
        let items = Items(.notRegistered)
        items.refuses = true
        let model = items.model()
        model.set(true)
        XCTAssertFalse(model.isOn)
        XCTAssertEqual(model.error, "macOS did not change it: Operation not permitted")

        let on = Items(.enabled)
        on.refuses = true
        let kept = on.model()
        kept.set(false)
        XCTAssertTrue(kept.isOn, "macOS still has it")
        XCTAssertNotNil(kept.error)
    }

    @MainActor func testAChangeMadeInSystemSettingsIsReadAndClearsTheError() {
        let items = Items(.notRegistered)
        items.refuses = true
        let model = items.model()
        model.set(true)
        items.status = .enabled
        model.refresh()
        XCTAssertTrue(model.isOn)
        XCTAssertNil(model.error)
    }
}
