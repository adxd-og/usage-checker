import XCTest
@testable import Omelette

/// Features 4.5 § F7: the words of the keys, in Settings and on the strip.
final class HotkeyCopyTests: XCTestCase {
    /// A press that Brioche took and answered nothing with is said, with what to do next.
    func testAPressThatAnsweredNothingSaysWhatToDoNext() {
        XCTAssertEqual(HotkeyCopy.notAnsweredTitle, "Not answered")
        XCTAssertEqual(HotkeyCopy.notAnswered(.early), "Press again.")
        XCTAssertEqual(HotkeyCopy.notAnswered(.keyStillDown), "Press again.")
        XCTAssertEqual(HotkeyCopy.notAnswered(.expired), "The request ran out. Answer it in the terminal.")
    }
}
