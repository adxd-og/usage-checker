import XCTest
@testable import Omelette

/// Features 4.5 § F7: a key held down is one press, also when it outlives the request it answered.
final class HotkeyPressesTests: XCTestCase {
    func testAKeyHeldDownIsOnePressUntilItIsReleased() {
        var presses = HotkeyPresses()
        XCTAssertEqual(presses.pressed(.allow), .new)
        XCTAssertEqual(presses.pressed(.allow), .repeated)
        presses.released(.allow)
        XCTAssertEqual(presses.pressed(.allow), .new)
    }

    func testEachKeyIsHeldOnItsOwn() {
        var presses = HotkeyPresses()
        XCTAssertEqual(presses.pressed(.allow), .new)
        XCTAssertEqual(presses.pressed(.deny), .new)
        presses.released(.deny)
        XCTAssertEqual(presses.pressed(.allow), .repeated)
    }

    /// Its request was answered and the keys given back while it was down; the next request asks for
    /// them again with ⌃⌥⌘ still pressed.
    func testAKeyStillDownWhenItIsAskedForAgainIsNotANewPress() {
        var presses = HotkeyPresses()
        XCTAssertEqual(presses.pressed(.allow), .new)
        presses.registered(.allow, chordIsDown: true)
        presses.registered(.deny, chordIsDown: true)
        XCTAssertEqual(presses.pressed(.allow), .stillDown)
        XCTAssertEqual(presses.pressed(.allow), .stillDown)
        XCTAssertEqual(presses.pressed(.deny), .new, "the modifiers are down, this key was not")
        presses.released(.allow)
        XCTAssertEqual(presses.pressed(.allow), .new)
    }

    /// The release of a key that has been given back is told to nobody.
    func testAReleaseNobodySawIsForgottenOnceTheModifiersAreUp() {
        var presses = HotkeyPresses()
        XCTAssertEqual(presses.pressed(.allow), .new)
        presses.registered(.allow, chordIsDown: false)
        XCTAssertEqual(presses.pressed(.allow), .new)
    }
}
