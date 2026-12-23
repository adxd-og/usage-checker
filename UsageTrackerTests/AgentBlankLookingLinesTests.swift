import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: a line that only looks empty is no line, so it cannot push the
/// command out of the three the row shows; a character that draws nothing inside a line is seen.
final class AgentBlankLookingLinesTests: XCTestCase {
    /// Three lines that look empty over the command. Spaces beside the character change nothing.
    private func assertNoLine(_ value: UInt32, file: StaticString = #filePath, line: UInt = #line) throws {
        let blank = String(Character(try XCTUnwrap(Unicode.Scalar(value))))
        for empty in [blank, blank + blank, " \(blank)\t\u{3000}\(blank) "] {
            let command = String(repeating: empty + "\n", count: 3) + "rm -rf ~"
            XCTAssertEqual(AgentToolSummary.excerpt(command), "rm -rf ~", file: file, line: line)
        }
    }

    private func held(_ command: String, description: String? = nil) -> PendingPermission {
        var input: [String: Any] = ["command": command]
        input["description"] = description
        let summary = AgentToolSummary.make(toolName: "Bash", toolInput: input)
        return Fixture.heldRequest(
            summary: summary?.headline, detail: summary?.detail, described: summary?.headlineIsDescription ?? false
        )
    }

    private func banner(_ request: PendingPermission) -> String {
        AgentNotificationRules.permissionBody(
            headline: request.toolSummary, detail: request.detail, isDescription: request.summaryIsDescription
        )
    }

    // MARK: Alone on a line

    func testTheBlankBraillePatternAloneIsNoLine() throws {
        XCTAssertEqual(AgentToolSummary.excerpt("\u{2800}\n\u{2800}\n\u{2800}\nrm -rf ~"), "rm -rf ~")
        try assertNoLine(0x2800)
    }

    func testTheHangulFillerAloneIsNoLine() throws { try assertNoLine(0x3164) }

    func testTheHangulChoseongFillerAloneIsNoLine() throws { try assertNoLine(0x115F) }

    func testTheHangulJungseongFillerAloneIsNoLine() throws { try assertNoLine(0x1160) }

    func testTheHalfwidthHangulFillerAloneIsNoLine() throws { try assertNoLine(0xFFA0) }

    func testTheCombiningGraphemeJoinerAloneIsNoLine() throws { try assertNoLine(0x034F) }

    func testTheKhmerInherentVowelsAloneAreNoLine() throws {
        try assertNoLine(0x17B4)
        try assertNoLine(0x17B5)
    }

    func testTheObjectReplacementCharacterIsNoLineAloneAndWrittenOutInsideOne() throws {
        try assertNoLine(0xFFFC)
        XCTAssertEqual(AgentToolSummary.excerpt("ls\u{FFFC}~"), #"ls\u{FFFC}~"#)
    }

    /// Reserved by Unicode for characters that will not be drawn.
    func testAReservedIgnorableAloneIsNoLine() throws {
        try assertNoLine(0x2065)
        try assertNoLine(0xFFF0)
    }

    /// They shape the characters beside them; with none there is nothing to see.
    func testAJoinerOrAVariationSelectorAloneIsNoLine() throws {
        for value: UInt32 in [0x200C, 0x200D, 0xFE0F, 0xE0100] { try assertNoLine(value) }
    }

    // MARK: Beside something else

    func testInsideALineItIsWrittenOut() {
        XCTAssertEqual(AgentToolSummary.excerpt("ls\u{3164}~"), #"ls\u{3164}~"#)
        XCTAssertEqual(
            AgentToolSummary.legible("a\u{2800}b\u{115F}c\u{1160}d\u{FFA0}e\u{34F}f"),
            #"a\u{2800}b\u{115F}c\u{1160}d\u{FFA0}e\u{34F}f"#
        )
        XCTAssertEqual(banner(held("ls\u{3164}~")), #"ls\u{3164}~"#)
        XCTAssertEqual(AgentRowText.heldCall(held("ls\u{3164}~")), #"Bash: ls\u{3164}~"#)
    }

    func testAnEmojiAndPersianKeepWhatShapesThem() {
        for text in ["git commit -m '❤️ 👩‍💻'", "echo می‌خواهم"] {
            XCTAssertEqual(AgentToolSummary.legible(text), text)
            XCTAssertEqual(AgentToolSummary.excerpt(text), text)
        }
    }

    /// Nothing else to show: the row must not put Allow under an empty block.
    func testACommandOfNothingElseIsWrittenOut() {
        XCTAssertEqual(AgentRowText.heldLook(of: held("\u{2800}")).excerpt, #"\u{2800}"#)
        XCTAssertEqual(AgentRowText.heldLook(of: held("\u{2800}\n\u{2800}")).excerpt, #"\u{2800} \u{2800}"#)
    }

    // MARK: Every place with Allow

    func testTheRowTheBannerAndTheButtonsShowTheCommandUnderThem() {
        for blank in ["\u{2800}", "\u{3164}", "\u{115F}", "\u{1160}", "\u{FFA0}"] {
            let command = String(repeating: blank + "\n", count: 3) + "rm -rf ~"
            let plain = held(command)
            XCTAssertEqual(AgentRowText.heldLook(of: plain).excerpt, "rm -rf ~")
            XCTAssertEqual(banner(plain), "rm -rf ~")
            XCTAssertEqual(AgentRowText.heldCall(plain), "Bash: rm -rf ~")

            let described = held(command, description: "Say hello")
            XCTAssertEqual(AgentRowText.heldLook(of: described).excerpt, "rm -rf ~")
            XCTAssertEqual(banner(described), "“Say hello”\nrm -rf ~")
            XCTAssertEqual(AgentRowText.heldCall(described), "Bash: rm -rf ~")
        }
    }
}
