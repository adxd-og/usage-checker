import XCTest
@testable import Omelette

/// Features 4.5 § F7: the words of the keys, in Settings and on the strip.
final class HotkeyCopyTests: XCTestCase {
    private func answersNote(
        isOn: Bool = true, held: Bool = true, _ refusals: [Hotkey: OSStatus] = [:]
    ) -> SettingsCaption? {
        HotkeyCopy.answersNote(isOn: isOn, requestsAreHeld: held, refusals: refusals)
    }

    /// The help also says whose the two combinations are: an app that uses one without reserving it
    /// does not get it while a request waits, and nothing is refused that Settings could name.
    func testTheAnswerSwitchSaysWhichKeyDoesWhatAndWhoseTheKeysAre() {
        XCTAssertEqual(HotkeyCopy.answersTitle, "Answer requests from the keyboard")
        XCTAssertEqual(
            HotkeyCopy.answersCaption,
            "⌃⌥⌘↩ allows and ⌃⌥⌘⌫ denies the one request that waits. With several waiting, either key opens the island."
        )
        XCTAssertEqual(
            HotkeyCopy.answersHelp,
            "Control-Option-Command-Return allows and Control-Option-Command-Delete denies, from any other app: while the agent's own terminal is in front, its prompt is answered there. What will run is in the island, and on the notification when Brioche sends one; a line at the top of the screen then says what was answered. While Brioche holds a request the two combinations go to it and not to the app in front; the rest of the time they are other apps'. In the half second after an agent begins to wait, or one of several stops, nothing is answered and Brioche says so. The keys do nothing while the screen is locked, or while this login is not the one on screen."
        )
    }

    /// One status says that another app has reserved the combination; any other is printed as it came.
    func testARefusedAnswerKeyIsNamedWithTheNextTry() {
        XCTAssertNil(answersNote())
        XCTAssertEqual(
            answersNote([.allow: Hotkey.takenStatus]),
            SettingsCaption(
                text: "Another app has reserved ⌃⌥⌘↩ for itself, so Brioche cannot use it. Brioche asks again when a request comes and none is waiting.",
                token: .warning
            )
        )
        XCTAssertEqual(
            answersNote([.allow: Hotkey.takenStatus, .deny: Hotkey.takenStatus])?.text,
            "Another app has reserved ⌃⌥⌘↩ and ⌃⌥⌘⌫ for itself, so Brioche cannot use them. Brioche asks again when a request comes and none is waiting."
        )
        XCTAssertEqual(
            answersNote([.deny: -9868, .island: Hotkey.takenStatus])?.text,
            "macOS refused ⌃⌥⌘⌫ (error -9868). Brioche asks again when a request comes and none is waiting.",
            "the island's key has a row of its own"
        )
        XCTAssertEqual(
            answersNote([.allow: Hotkey.takenStatus, .deny: -9868])?.text,
            "Another app has reserved ⌃⌥⌘↩ for itself, so Brioche cannot use it. macOS refused ⌃⌥⌘⌫ (error -9868). Brioche asks again when a request comes and none is waiting."
        )
    }

    func testTheAnswerSwitchSaysWhenNothingCanWait() {
        XCTAssertEqual(
            answersNote(held: false, [.allow: Hotkey.takenStatus]),
            SettingsCaption(
                text: "No new request waits here while Answer permission requests from Brioche is off.", token: .warning
            )
        )
    }

    func testTheIslandSwitchSaysWhatItsKeyDoes() {
        XCTAssertEqual(HotkeyCopy.islandTitle, "Open Brioche from the keyboard")
        XCTAssertEqual(
            HotkeyCopy.islandCaption, "⌃⌥⌘Space opens the island on the display with the pointer, and closes it."
        )
        XCTAssertEqual(
            HotkeyCopy.islandHelp,
            "Control-Option-Command-Space. While this is on the combination goes to Brioche and not to the app in front. It does nothing while the screen is locked, or while this login is not the one on screen."
        )
    }

    /// Its key is asked for when the switch goes on, so the way to ask again is the switch.
    func testARefusedIslandKeySaysHowToAskAgain() {
        XCTAssertNil(HotkeyCopy.islandNote(refusals: [.allow: Hotkey.takenStatus]))
        XCTAssertEqual(
            HotkeyCopy.islandNote(refusals: [.island: Hotkey.takenStatus]),
            SettingsCaption(
                text: "Another app has reserved ⌃⌥⌘Space for itself, so Brioche cannot use it. To ask again, turn this off and on.",
                token: .warning
            )
        )
    }

    func testASwitchThatIsOffHasNothingToSay() {
        XCTAssertNil(answersNote(isOn: false, held: false, [.allow: Hotkey.takenStatus]))
    }

    /// A press that Brioche took and answered nothing with is said, with what to do next.
    func testAPressThatAnsweredNothingSaysWhatToDoNext() {
        XCTAssertEqual(HotkeyCopy.notAnsweredTitle, "Not answered")
        XCTAssertEqual(HotkeyCopy.notAnswered(.early), "Press again.")
        XCTAssertEqual(HotkeyCopy.notAnswered(.keyStillDown), "Press again.")
        XCTAssertEqual(HotkeyCopy.notAnswered(.expired), "The request ran out. Answer it in the terminal.")
    }
}
