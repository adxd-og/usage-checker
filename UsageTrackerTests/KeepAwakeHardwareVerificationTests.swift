import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O22 ("or while a mode is armed or owed") and the session's ruling
/// 2 on the plan: a Mac with no lid and no battery keeps the card while the sleep flag may be set.
///
/// The one owed state that carries no failure of its own: Reset keep awake that could not clear
/// the flag sets `resetIncomplete` and leaves `failure` empty.
final class KeepAwakeHardwareResetVerificationTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_793_000_000)

    @MainActor
    func testADesktopKeepsTheCardAfterAResetThatLeftTheFlagSetAndLosesItAfterOneThatCleared() async {
        let helper = KeepAwakeFakeHelper(statuses: [.enabled]) { _ in .failure(.helperTimedOut) }
        helper.with { storage in
            storage.flags = [.set]
            storage.adminResult = .adminCancelled
        }
        let model = KeepAwakeModel(
            client: KeepAwakeClient(dependencies: helper.dependencies()),
            floorEnabled: { true }, rememberDuration: { _ in }, resetSettings: {},
            hardware: KeepAwakeHardware(hasBuiltInDisplay: false, hasBattery: false)
        )
        XCTAssertFalse(model.isShown, "nothing is on and nothing has failed")

        await model.reset(now: t0)

        XCTAssertTrue(model.resetIncomplete)
        XCTAssertNil(model.failure, "the card is not shown for a failure here")
        XCTAssertTrue(model.isShown, "the Mac may still be unable to sleep, and the card says so")

        helper.with { storage in
            storage.flags = [.cleared]
            storage.adminResult = nil
        }
        await model.reset(now: t0 + 60)

        XCTAssertFalse(model.resetIncomplete)
        XCTAssertFalse(model.isShown)
    }
}
