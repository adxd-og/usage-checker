import Security
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U3, O33: a save the keychain refused emptied the field and said
/// nothing, so a key pasted from a page shown once was gone.
final class AdminKeySaveTests: XCTestCase {
    func testASaveThatWorksEmptiesTheField() {
        var saved: [String] = []
        let result = AdvancedSettingsCopy.saveAdminKey(draft: "sk-ant-admin01-a", save: { saved.append($0) })
        XCTAssertEqual(saved, ["sk-ant-admin01-a"])
        XCTAssertEqual(result, AdvancedSettingsCopy.AdminKeySave(draft: "", error: nil))
    }

    func testASaveThatFailsKeepsTheDraftAndSaysWhyEachTime() {
        let refused = KeychainStore.saveError(status: errSecInteractionNotAllowed)
        var draft = "sk-ant-admin01-a"
        for _ in 1...2 {
            let result = AdvancedSettingsCopy.saveAdminKey(draft: draft, save: { _ in throw refused })
            draft = result.draft
            XCTAssertEqual(draft, "sk-ant-admin01-a")
            XCTAssertEqual(result.error, "The key was not saved: \(refused.localizedDescription)")
        }
    }

    /// The system's words, not "The operation couldn't be completed. (KeychainStore error -25308.)".
    func testTheKeychainsErrorHasWords() {
        let error = KeychainStore.saveError(status: errSecInteractionNotAllowed)
        XCTAssertEqual(error.code, Int(errSecInteractionNotAllowed))
        XCTAssertEqual(error.localizedDescription, SecCopyErrorMessageString(errSecInteractionNotAllowed, nil) as String?)
        XCTAssertFalse(error.localizedDescription.contains("KeychainStore"))
    }

    /// Spec 2026-12-23 UX pass § U3, O17: a save waits, on the main thread, for the lock macOS's
    /// dialog holds.
    func testSaveWaitsForTheKeychainDialog() {
        XCTAssertTrue(AdvancedSettingsCopy.canSave(draft: "sk-ant-admin01-a", isAsking: false))
        XCTAssertFalse(AdvancedSettingsCopy.canSave(draft: "sk-ant-admin01-a", isAsking: true))
        XCTAssertFalse(AdvancedSettingsCopy.canSave(draft: "", isAsking: false))
    }

    // MARK: - Delete goes the way Save goes

    func testDeleteWaitsForTheKeychainDialog() {
        XCTAssertTrue(AdvancedSettingsCopy.canDelete(isAsking: false))
        XCTAssertFalse(AdvancedSettingsCopy.canDelete(isAsking: true))
    }

    func testADeleteThatWorksSaysNothingAndTheKeyIsLookedUpAgain() {
        var steps: [String] = []
        let error = AdvancedSettingsCopy.deleteAdminKey(
            delete: { steps.append("delete") }, deleted: { steps.append("deleted") }
        )
        XCTAssertNil(error)
        XCTAssertEqual(steps, ["delete", "deleted"])
    }

    /// The key is still there. Looked up now, a locked keychain would answer that there is none:
    /// the row would read "Not set" and Delete would be gone.
    func testADeleteThatFailsSaysWhyAndLeavesTheRowAsItWas() {
        let refused = KeychainStore.saveError(status: errSecAuthFailed)
        var deleted = false
        let error = AdvancedSettingsCopy.deleteAdminKey(delete: { throw refused }, deleted: { deleted = true })
        XCTAssertEqual(error, "The key was not deleted: \(refused.localizedDescription)")
        XCTAssertFalse(deleted)
    }
}

/// Spec 2026-12-23 UX pass § U3, O33 (session's rulings): a save deleted the old key before it
/// added the new one, so a save the keychain refused left none. It is replaced in place now, and
/// deleted only where this build could not read what stays.
final class AdminKeyReplacementTests: XCTestCase {
    /// The keychain's side: one item at most, and what it answers when it refuses.
    private final class Vault {
        var item: [String: Any]?
        var isUnlocked = true
        /// False for an item another build added: this one is not on its access list.
        var isReadable = true
        var updateRefusal: OSStatus?
        var deleteRefusal: OSStatus?
        var addRefusal: OSStatus?
        var calls: [String] = []

        init(key: String?) {
            item = key.map { [kSecValueData as String: Data($0.utf8)] }
        }

        /// What is stored, whoever may read it.
        var key: String? {
            (item?[kSecValueData as String] as? Data).flatMap { String(data: $0, encoding: .utf8) }
        }

        var writes: KeychainStore.Writes {
            KeychainStore.Writes(
                isUnlocked: { self.isUnlocked },
                update: { _, changes in
                    self.calls.append("update")
                    guard let old = self.item else { return errSecItemNotFound }
                    if let refusal = self.updateRefusal { return refusal }
                    self.item = old.merging(changes as? [String: Any] ?? [:]) { _, new in new }
                    return errSecSuccess
                },
                read: {
                    self.calls.append("read")
                    return self.isReadable ? self.key : nil
                },
                delete: { _ in
                    self.calls.append("delete")
                    if let refusal = self.deleteRefusal { return refusal }
                    self.item = nil
                    return errSecSuccess
                },
                add: { new in
                    self.calls.append("add")
                    if let refusal = self.addRefusal { return refusal }
                    guard self.item == nil else { return errSecDuplicateItem }
                    self.item = new as? [String: Any]
                    self.isReadable = true
                    return errSecSuccess
                }
            )
        }
    }

    private func save(_ key: String, in vault: Vault) -> NSError? {
        do {
            try KeychainStore.saveAdminKey(key, through: vault.writes)
            return nil
        } catch {
            return error as NSError
        }
    }

    private func delete(in vault: Vault) -> NSError? {
        do {
            try KeychainStore.deleteAdminKey(through: vault.writes)
            return nil
        } catch {
            return error as NSError
        }
    }

    /// A locked keychain answers a write with a panel, and Save raises none.
    func testALockedKeychainIsNotWrittenToAndTheOldKeyStays() {
        let vault = Vault(key: "old")
        vault.isUnlocked = false
        XCTAssertEqual(
            save("new", in: vault)?.localizedDescription, "Your keychain is locked. Unlock it and save again."
        )
        XCTAssertEqual(vault.calls, [])
        XCTAssertEqual(vault.key, "old")
    }

    func testAReplacementThatFailsForAnotherReasonKeepsTheOldKey() {
        let vault = Vault(key: "old")
        vault.updateRefusal = errSecIO
        XCTAssertEqual(save("new", in: vault)?.code, Int(errSecIO))
        XCTAssertEqual(vault.calls, ["update", "read"])
        XCTAssertEqual(vault.key, "old")
    }

    /// The Admin key was saved by a build with another signature, and macOS let this one change it.
    func testAKeyThisBuildCannotReadBackIsDeletedAndAddedAgain() {
        let vault = Vault(key: "old")
        vault.isReadable = false
        XCTAssertNil(save("new", in: vault))
        XCTAssertEqual(vault.calls, ["update", "read", "delete", "add"])
        XCTAssertEqual(vault.key, "new")
        XCTAssertTrue(vault.isReadable)
    }

    /// The same item where macOS refuses the change, by whatever code it says so.
    func testAnItemThatRefusesTheUpdateIsDeletedAndAddedAgain() {
        for refusal in [
            errSecInteractionNotAllowed, errSecAuthFailed, errSecInteractionRequired, errSecNoAccessForItem,
            errSecInvalidOwnerEdit,
        ] {
            let vault = Vault(key: "old")
            vault.isReadable = false
            vault.updateRefusal = refusal
            XCTAssertNil(save("new", in: vault), "\(refusal)")
            XCTAssertEqual(vault.calls, ["update", "delete", "add"], "\(refusal)")
            XCTAssertEqual(vault.key, "new", "\(refusal)")
        }

        let unlisted = Vault(key: "old")
        unlisted.isReadable = false
        unlisted.updateRefusal = errSecIO
        XCTAssertNil(save("new", in: unlisted))
        XCTAssertEqual(unlisted.calls, ["update", "read", "delete", "add"], "a key it cannot read is no reason to stop")
        XCTAssertEqual(unlisted.key, "new")
    }

    func testAnAddThatFailsAfterTheDeleteSaysTheOldKeyIsGone() throws {
        let vault = Vault(key: "old")
        vault.isReadable = false
        vault.addRefusal = errSecIO
        let error = try XCTUnwrap(save("new", in: vault))
        XCTAssertEqual(error.code, Int(errSecIO))
        XCTAssertTrue(
            error.localizedDescription.hasSuffix("The key stored before is gone, so none is stored now."),
            error.localizedDescription
        )
        XCTAssertEqual(AdvancedSettingsCopy.maskedKey(vault.key), "Not set")
    }

    func testADeleteThatIsRefusedLeavesTheOldKey() {
        let vault = Vault(key: "old")
        vault.isReadable = false
        vault.updateRefusal = errSecAuthFailed
        vault.deleteRefusal = errSecAuthFailed
        XCTAssertEqual(save("new", in: vault)?.code, Int(errSecAuthFailed))
        XCTAssertEqual(vault.calls, ["update", "delete"])
        XCTAssertEqual(vault.key, "old")
    }

    func testASaveReplacesTheKeyInPlace() {
        let vault = Vault(key: "old")
        XCTAssertNil(save("new", in: vault))
        XCTAssertEqual(vault.key, "new")
        XCTAssertEqual(vault.calls, ["update", "read"])
    }

    func testTheFirstKeyIsAddedForThisMacAlone() throws {
        let vault = Vault(key: nil)
        XCTAssertNil(save("first", in: vault))
        XCTAssertEqual(vault.key, "first")
        XCTAssertEqual(vault.calls, ["update", "add"])
        let item = try XCTUnwrap(vault.item)
        XCTAssertEqual(item[kSecAttrService as String] as? String, KeychainStore.service)
        XCTAssertEqual(item[kSecAttrAccount as String] as? String, KeychainStore.account)
        XCTAssertEqual(
            item[kSecAttrAccessible as String] as? String, kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
        )
        XCTAssertEqual(item[kSecAttrSynchronizable as String] as? Bool, false)
    }

    func testAFirstKeyThatCannotBeAddedIsAnError() throws {
        let vault = Vault(key: nil)
        vault.addRefusal = errSecAuthFailed
        let error = try XCTUnwrap(save("new", in: vault))
        XCTAssertEqual(error.code, Int(errSecAuthFailed))
        XCTAssertFalse(error.localizedDescription.contains("is gone"), "there was none before")
        XCTAssertNil(vault.key)
        XCTAssertEqual(vault.calls, ["update", "add"])
    }

    // MARK: - Delete

    func testDeleteTakesTheKeyAway() {
        let vault = Vault(key: "old")
        XCTAssertNil(delete(in: vault))
        XCTAssertEqual(vault.calls, ["delete"])
        XCTAssertNil(vault.key)
    }

    func testDeleteAsksForTheAdminKeyAlone() {
        var asked: [String: Any]?
        var writes = Vault(key: "old").writes
        writes.delete = { query in
            asked = query as? [String: Any]
            return errSecSuccess
        }
        XCTAssertNoThrow(try KeychainStore.deleteAdminKey(through: writes))
        XCTAssertEqual(asked?[kSecAttrService as String] as? String, KeychainStore.service)
        XCTAssertEqual(asked?[kSecAttrAccount as String] as? String, KeychainStore.account)
    }

    /// Another copy of the app deleted it, or the user did in Keychain Access: it is gone.
    func testAKeyThatIsAlreadyGoneCountsAsDeleted() {
        let vault = Vault(key: nil)
        vault.deleteRefusal = errSecItemNotFound
        XCTAssertNil(delete(in: vault))
    }

    func testALockedKeychainIsNotAskedToDelete() {
        let vault = Vault(key: "old")
        vault.isUnlocked = false
        XCTAssertEqual(
            delete(in: vault)?.localizedDescription, "Your keychain is locked. Unlock it and delete again."
        )
        XCTAssertEqual(vault.calls, [])
        XCTAssertEqual(vault.key, "old")
    }

    /// In macOS's own words, as a failed save is.
    func testAKeyThatWillNotBeDeletedIsAnError() throws {
        for refusal in [errSecAuthFailed, errSecInteractionNotAllowed, errSecIO] {
            let vault = Vault(key: "old")
            vault.deleteRefusal = refusal
            let error = try XCTUnwrap(delete(in: vault), "\(refusal)")
            XCTAssertEqual(error.code, Int(refusal))
            XCTAssertEqual(error.localizedDescription, SecCopyErrorMessageString(refusal, nil) as String?)
            XCTAssertEqual(vault.key, "old", "\(refusal)")
        }
    }
}
