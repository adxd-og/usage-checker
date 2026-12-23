import Network
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2, O12: a poll made while the Mac has no network path counts for
/// nothing. The monitor is macOS's; the rule is what it is asked.
final class NetworkPathTests: XCTestCase {
    func testOnlyAPathThatCannotBeHadIsNoNetwork() {
        XCTAssertTrue(NetworkPath.isOnline(.satisfied))
        XCTAssertTrue(NetworkPath.isOnline(.requiresConnection), "it comes up when a request asks for it")
        XCTAssertFalse(NetworkPath.isOnline(.unsatisfied))
    }
}
