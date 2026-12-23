import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, S19: "1 needs you" / "2 need you" through one rule.
final class NeedsYouCopyTests: XCTestCase {
    func testOneNeedsAndSeveralNeed() {
        XCTAssertEqual(NeedsYouCopy.count(1), "1 needs you")
        XCTAssertEqual(NeedsYouCopy.count(2), "2 need you")
        XCTAssertEqual(NeedsYouCopy.count(11), "11 need you")
    }

    func testTheStateHasOneName() {
        XCTAssertEqual(NeedsYouCopy.state, "Needs you")
    }
}
