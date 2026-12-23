import ServiceManagement
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O22: on a desktop Mac the card offered to survive a lid that is
/// not there. It shows where a lid or a battery is, and wherever a mode is on or may be.
final class KeepAwakeHardwareTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)
    private let desktop = KeepAwakeHardware(hasBuiltInDisplay: false, hasBattery: false)

    func testABuiltInDisplayOrABatteryShowsIt() {
        XCTAssertTrue(KeepAwakeHardware.isShown(.portable, isArmed: false, isOwed: false))
        XCTAssertTrue(KeepAwakeHardware.isShown(.init(hasBuiltInDisplay: true, hasBattery: false), isArmed: false, isOwed: false), "an iMac")
        XCTAssertTrue(KeepAwakeHardware.isShown(.init(hasBuiltInDisplay: false, hasBattery: true), isArmed: false, isOwed: false), "a MacBook with its lid closed")
        XCTAssertFalse(KeepAwakeHardware.isShown(desktop, isArmed: false, isOwed: false))
    }

    func testAModeThatIsOnOrMayBeShowsItAnywhere() {
        XCTAssertTrue(KeepAwakeHardware.isShown(desktop, isArmed: true, isOwed: false))
        XCTAssertTrue(KeepAwakeHardware.isShown(desktop, isArmed: false, isOwed: true))
        XCTAssertTrue(
            KeepAwakeHardware.isShown(desktop, isArmed: false, isOwed: false, hasFailure: true),
            "its line is the only thing that says the Mac may stay awake"
        )
    }

    @MainActor private func model(on hardware: KeepAwakeHardware, _ helper: KeepAwakeFakeHelper) -> KeepAwakeModel {
        KeepAwakeModel(
            client: KeepAwakeClient(dependencies: helper.dependencies()),
            floorEnabled: { true }, rememberDuration: { _ in }, resetSettings: {}, hardware: hardware
        )
    }

    /// A Mac mini with a mode already on when Brioche starts: the launch refresh brings the card.
    @MainActor func testADesktopShowsItOnceTheHelperSaysAModeIsOn() async {
        let t0 = self.t0
        let model = model(on: desktop, KeepAwakeFakeHelper(statuses: [.enabled]) { _ in
            .success(KeepAwakeReply(state: .armed(deadline: t0 + 7_200, floorEnabled: true), failure: nil))
        })
        XCTAssertFalse(model.isShown)
        await model.refresh(now: t0)
        XCTAssertTrue(model.isShown)
    }

    @MainActor func testADesktopShowsItWhileTheHelpersStateIsUnknown() async {
        let t0 = self.t0
        let model = model(on: desktop, KeepAwakeFakeHelper(statuses: [.enabled]) { _ in .failure(.helperTimedOut) })
        await model.refresh(now: t0)
        XCTAssertTrue(model.needsReconcile)
        XCTAssertTrue(model.isShown)
    }

    @MainActor func testADesktopWithNoHelperDoesNotShowIt() async {
        let model = model(on: desktop, KeepAwakeFakeHelper(statuses: [.notRegistered]))
        await model.refresh(now: t0)
        XCTAssertFalse(model.isShown)
    }

    /// Cancel on a Mac mini, and the sleep flag reads back set: the mode has ended, and the Mac
    /// still does not sleep. The card says so until a later reply is clean.
    @MainActor func testADesktopKeepsTheCardWhileItHasAFailureToShow() async {
        let t0 = self.t0
        let helper = KeepAwakeFakeHelper(statuses: [.enabled]) { _ in
            .success(KeepAwakeReply(state: .ended(at: t0, reason: .cancelled), failure: .readBack(expected: false)))
        }
        let model = self.model(on: desktop, helper)
        await model.refresh(now: t0)
        XCTAssertFalse(model.state.isArmed)
        XCTAssertFalse(model.needsReconcile)
        XCTAssertEqual(model.failure, .readBack(expected: false))
        XCTAssertTrue(model.isShown)

        helper.with { storage in
            storage.reply = { _ in .success(KeepAwakeReply(state: .ended(at: t0, reason: .cancelled), failure: nil)) }
        }
        await model.refresh(now: t0 + 60)
        XCTAssertNil(model.failure)
        XCTAssertFalse(model.isShown)
    }
}
