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
}
