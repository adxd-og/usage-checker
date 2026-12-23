import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Omelette

/// Features 4.5 § F7: three fixed keys, named by key code so no keyboard layout moves them.
final class HotkeyTests: XCTestCase {
    func testTheKeysAreTheOnesTheSpecNames() {
        XCTAssertEqual(Hotkey.allow.keyCode, UInt32(kVK_Return))
        XCTAssertEqual(Hotkey.deny.keyCode, UInt32(kVK_Delete))
        XCTAssertEqual(Hotkey.island.keyCode, UInt32(kVK_Space))
        XCTAssertEqual(Hotkey.carbonModifiers, UInt32(controlKey | optionKey | cmdKey))
        XCTAssertEqual(Hotkey.modifiers, [.control, .option, .command])
        XCTAssertEqual(Hotkey.takenStatus, OSStatus(eventHotKeyExistsErr))
    }

    func testAKeyIsWrittenAsItIsPressed() {
        XCTAssertEqual(Hotkey.allow.symbols, "⌃⌥⌘↩")
        XCTAssertEqual(Hotkey.deny.symbols, "⌃⌥⌘⌫")
        XCTAssertEqual(Hotkey.island.symbols, "⌃⌥⌘Space")
    }

    func testTwoKeysAnswerAndTheThirdDoesNot() {
        XCTAssertEqual(Hotkey.answers, [.allow, .deny])
        XCTAssertEqual(Hotkey.allow.decision, .allow)
        XCTAssertEqual(Hotkey.deny.decision, .deny)
        XCTAssertNil(Hotkey.island.decision)
    }
}
