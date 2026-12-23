import Foundation
import Security

enum KeychainStore {
    static let service = "com.usagetracker.anthropic-admin"
    static let account = "admin-api-key"

    /// What a save or a delete asks the keychain, so a test can stand in for it. None of the live calls may
    /// raise a dialog: each runs with this process's keychain UI off, as the silent reads do, and
    /// nothing is asked of a keychain that is not certainly unlocked (`KeychainNoUI`).
    struct Writes {
        var isUnlocked: () -> Bool
        var update: (_ query: CFDictionary, _ changes: CFDictionary) -> OSStatus
        /// The key as this build reads it, silently.
        var read: () -> String?
        var delete: (_ query: CFDictionary) -> OSStatus
        var add: (_ item: CFDictionary) -> OSStatus

        static var live: Writes {
            Writes(
                isUnlocked: { KeychainNoUI.isDefaultKeychainCertainlyUnlocked },
                update: { query, changes in KeychainNoUI.withoutUI { SecItemUpdate(query, changes) } },
                read: { KeychainStore.loadAdminKey() },
                delete: { query in KeychainNoUI.withoutUI { SecItemDelete(query) } },
                add: { item in KeychainNoUI.withoutUI { SecItemAdd(item, nil) } }
            )
        }
    }

    /// Replaces the key in place, or adds the first one, and leaves a key this build can read.
    ///
    /// An item another build added (a Debug copy's, one from before a new certificate) keeps that
    /// build's access list through an update, so the new key would be there and unreadable. Where
    /// the item refuses the update, or cannot be read back after it, it is deleted and added again.
    /// Every other failure leaves the old key as it was.
    static func saveAdminKey(_ key: String, through writes: Writes = .live) throws {
        guard writes.isUnlocked() else { throw lockedError(retry: "save") }
        let data = Data(key.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let item = query.merging([
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
        ]) { _, new in new }

        // The value alone: the item keeps the accessibility it was added with.
        let updated = writes.update(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecItemNotFound {
            let added = writes.add(item as CFDictionary)
            guard added == errSecSuccess else { throw saveError(status: added) }
            return
        }
        if updated == errSecSuccess {
            if writes.read() == key { return }
        } else if !isAccessRefusal(updated), writes.read() != nil {
            // The old key is there and this build reads it: nothing is deleted.
            throw saveError(status: updated)
        }

        guard writes.isUnlocked() else { throw lockedError(retry: "save") }
        let deleted = writes.delete(query as CFDictionary)
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else { throw saveError(status: deleted) }
        let added = writes.add(item as CFDictionary)
        guard added == errSecSuccess else { throw saveError(status: added, oldKeyIsGone: true) }
    }

    /// The item will not be changed by this build, as opposed to a write that went wrong.
    static func isAccessRefusal(_ status: OSStatus) -> Bool {
        KeychainNoUI.isInteractionRequired(status)
            || [errSecInteractionRequired, errSecNoAccessForItem, errSecInvalidOwnerEdit].contains(status)
    }

    /// `retry` is what the button does, in the words "Unlock it and … again".
    static func lockedError(retry: String) -> NSError {
        NSError(
            domain: "KeychainStore", code: Int(errSecInteractionNotAllowed),
            userInfo: [NSLocalizedDescriptionKey: "Your keychain is locked. Unlock it and \(retry) again."]
        )
    }

    /// A failed save or delete in macOS's own words; a bare code reads as nothing under a Settings row.
    static func saveError(status: OSStatus, oldKeyIsGone: Bool = false) -> NSError {
        let words = SecCopyErrorMessageString(status, nil) as String? ?? "keychain error \(status)"
        let gone = oldKeyIsGone ? " The key stored before is gone, so none is stored now." : ""
        return NSError(domain: "KeychainStore", code: Int(status), userInfo: [NSLocalizedDescriptionKey: words + gone])
    }

    static func loadAdminKey() -> String? {
        guard KeychainNoUI.isDefaultKeychainUnlocked else { return nil }
        var item: AnyObject?
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
        ]
        // This is our own item, but a locked login keychain would still put an unlock
        // panel on screen from a background poll. Skip the admin card instead.
        KeychainNoUI.apply(to: &query)
        let q = query
        let status = KeychainNoUI.withoutUI { SecItemCopyMatching(q as CFDictionary, &item) }
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Takes the key away, as silently as a save. One that is not there is deleted already; after
    /// any other failure it is still stored.
    static func deleteAdminKey(through writes: Writes = .live) throws {
        guard writes.isUnlocked() else { throw lockedError(retry: "delete") }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let deleted = writes.delete(query as CFDictionary)
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else { throw saveError(status: deleted) }
    }
}
