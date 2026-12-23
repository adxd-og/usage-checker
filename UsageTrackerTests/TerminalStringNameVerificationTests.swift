import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P3, C, and its amendment A5: a cut name ends in "…"
/// inside both caps, the 64 characters and the 256 scalars.
final class TerminalStringNameVerificationTests: XCTestCase {
    private func scalars(_ text: String) -> [Unicode.Scalar] { Array(text.unicodeScalars) }

    /// The ellipsis takes a scalar as well as a character. Here the first sixty-three
    /// characters hold exactly 256 scalars, so it has no room until one of them goes.
    func testTheEllipsisCountsAgainstTheScalarCapToo() {
        let four = "e\u{301}\u{302}\u{303}"                           // one character, four scalars
        let eight = "e" + String(repeating: "\u{301}", count: 7)       // one character, eight scalars
        let filled = String(repeating: four, count: 62) + eight
        XCTAssertEqual(filled.count, 63)
        XCTAssertEqual(filled.unicodeScalars.count, 256)

        let cut = TerminalString.name(filled + "ab")

        XCTAssertEqual(cut.map(scalars), scalars(String(repeating: four, count: 62) + "…"))
        XCTAssertLessThanOrEqual(cut?.unicodeScalars.count ?? 0, 256)
        XCTAssertEqual(cut.flatMap { TerminalString.name($0) }.map(scalars), cut.map(scalars))
    }
}
