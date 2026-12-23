import Security
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O33, and the session's ruling 3 on the plan: "A normal failed
/// replacement (update fails for another reason, e.g. the keychain is locked) still keeps the old
/// key", and no keychain call of Save may raise a dialog.
final class AdminKeyLockedMidSaveVerificationTests: XCTestCase {
    /// Unlocked when Save looked, locked by the time of the write: macOS answers the update as it
    /// answers one that would need a panel. A delete now would raise that panel, or take the only
    /// key there is.
    func testAKeychainThatLocksDuringTheSaveIsNotAskedToDeleteAndTheOldKeyStays() {
        var unlocked = [true, false]
        var calls: [String] = []
        let writes = KeychainStore.Writes(
            isUnlocked: { unlocked.isEmpty ? false : unlocked.removeFirst() },
            update: { _, _ in calls.append("update"); return errSecInteractionNotAllowed },
            read: { calls.append("read"); return nil },
            delete: { _ in calls.append("delete"); return errSecSuccess },
            add: { _ in calls.append("add"); return errSecInteractionNotAllowed }
        )

        XCTAssertThrowsError(try KeychainStore.saveAdminKey("sk-ant-admin01-new", through: writes)) { error in
            XCTAssertEqual(error.localizedDescription, "Your keychain is locked. Unlock it and save again.")
        }
        XCTAssertEqual(calls, ["update"], "nothing but the refused update reached the keychain")
    }

    /// Ruling 3's delete and add: an item that is gone by the time of the delete is no reason to
    /// leave the Mac with no key.
    func testAnItemThatIsGoneByTheDeleteIsStillAdded() {
        var calls: [String] = []
        let writes = KeychainStore.Writes(
            isUnlocked: { true },
            update: { _, _ in calls.append("update"); return errSecAuthFailed },
            read: { nil },
            delete: { _ in calls.append("delete"); return errSecItemNotFound },
            add: { _ in calls.append("add"); return errSecSuccess }
        )

        XCTAssertNoThrow(try KeychainStore.saveAdminKey("sk-ant-admin01-new", through: writes))
        XCTAssertEqual(calls, ["update", "delete", "add"])
    }
}
