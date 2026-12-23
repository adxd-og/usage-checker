import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure, § P2, K3: a failure's strings are cleaned and capped at 200
/// characters. The cap is on what the card shows, so it comes after the cleaning: text that shows
/// nothing does not use it up.
final class KeepAwakeFailureCopyVerificationTests: XCTestCase {
    func testInvisibleTextDoesNotUseUpTheTwoHundredCharacters() {
        let padded = String(repeating: "\u{202E}\u{1B}\u{200E}\u{2066}", count: 100) + "the connection was lost"
        XCTAssertEqual(
            KeepAwakeFailureCopy.text(.helperUnavailable(reason: padded)),
            "The keep-awake helper did not answer: the connection was lost"
        )
    }
}
