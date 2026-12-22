import XCTest
@testable import Omelette

/// `TerminalString.echo`: what an error may repeat of the caller's own words, and that it says
/// when it did not repeat them as they came (spec 2026-12-23 backlog closure § P4, item 5).
final class TerminalStringEchoTests: XCTestCase {
    private let marker = " (invisible characters removed)"

    func testAStringWithNothingToRemoveComesBackAsItWas() {
        for text in ["tools/list", "--verbose", "Cafe\u{301}", "\u{1F468}\u{200D}\u{1F467}", "two words", ""] {
            XCTAssertEqual(TerminalString.echo(text), text)
        }
    }

    func testARemovedEscapeSequenceIsSaid() {
        XCTAssertEqual(TerminalString.echo("res\u{1B}[2Jources"), "res[2Jources" + marker)
    }

    /// The case the marker is for: without it the message would name a word the tool knows.
    func testATrimmedEdgeIsSaid() {
        for text in ["tools/list\n", "tools/list ", "\u{FEFF}tools/list"] {
            XCTAssertEqual(TerminalString.echo(text), "tools/list" + marker, text.debugDescription)
        }
    }

    func testAStringWithNothingVisibleIsAQuestionMarkAndSaysWhy() {
        XCTAssertEqual(TerminalString.echo("\u{202E}\u{200B}"), "?" + marker)
    }

    /// The ellipsis is one of the 200, and says the cut by itself.
    func testALongStringIsCutToTwoHundredCharactersWithAnEllipsis() {
        let whole = String(repeating: "x", count: 200)

        XCTAssertEqual(TerminalString.echo(whole), whole)
        XCTAssertEqual(
            TerminalString.echo(String(repeating: "x", count: 300)), String(repeating: "x", count: 199) + "…"
        )
    }

    func testALongStringThatWasAlsoCleanedSaysBoth() {
        XCTAssertEqual(
            TerminalString.echo("\u{1B}" + String(repeating: "x", count: 300)),
            String(repeating: "x", count: 199) + "…" + marker
        )
    }
}
