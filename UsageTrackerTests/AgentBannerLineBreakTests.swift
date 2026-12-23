import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: the banner puts a command nobody described on one line. A line
/// break decides what runs — after `#` it ends the comment — so the banner draws each one.
final class AgentBannerLineBreakTests: XCTestCase {
    /// The banner's body for a Bash call without a description.
    private func body(_ command: String) -> String {
        let summary = AgentToolSummary.make(toolName: "Bash", toolInput: ["command": command])
        return AgentNotificationRules.permissionBody(headline: summary?.headline, detail: summary?.detail)
    }

    func testACommandAfterACommentIsNotReadAsPartOfIt() {
        XCTAssertEqual(
            AgentNotificationRules.permissionBody(headline: "true # rm -rf ~", detail: "true # \nrm -rf ~"),
            "true # ⏎ rm -rf ~"
        )
        XCTAssertEqual(body("true # \nrm -rf ~"), "true # ⏎ rm -rf ~")
    }

    func testBlankLinesBetweenTwoCommandsAreOneMark() {
        XCTAssertEqual(body("\n \nnpm test\n\n \t\n\nrm -rf ~\n\n"), "npm test ⏎ rm -rf ~")
    }

    /// A shell takes the return as the last character of its line, so each one stands before its mark.
    func testAWindowsLineBreakShowsItsCarriageReturnBeforeTheMark() {
        XCTAssertEqual(
            body("npm ci\r\nnpm test\r\n\r\nrm -rf ~\r\n"), #"npm ci\u{D} ⏎ npm test\u{D} ⏎ \u{D} ⏎ rm -rf ~\u{D}"#
        )
    }

    func testACommandOfOneLineHasNoMark() {
        XCTAssertEqual(body("npm test"), "npm test")
        XCTAssertEqual(body("npm   test\t--watch\n"), "npm test --watch")
    }

    func testACutStillEndsInTheEllipsis() {
        let long = body(Array(repeating: "make clean", count: 60).joined(separator: "\n"))
        XCTAssertTrue(long.hasPrefix("make clean ⏎ make clean ⏎ "), long)
        XCTAssertEqual(long.count, AgentNotificationRules.maxPermissionBodyLength)
        XCTAssertTrue(long.hasSuffix("…"), long)
    }

    // MARK: Whatever whitespace stands around it

    /// The request the broker holds for a Bash call without a description.
    private func held(_ command: String) -> PendingPermission {
        let summary = AgentToolSummary.make(toolName: "Bash", toolInput: ["command": command])
        return Fixture.heldRequest(summary: summary?.headline, detail: summary?.detail)
    }

    private func banner(_ request: PendingPermission) -> String {
        AgentNotificationRules.permissionBanner(for: request, projectName: "alpha", source: .claude).body
    }

    /// Every scalar that `Character` or Foundation counts as whitespace. The two disagree on some.
    private static let whitespace = (UInt32(0)...0x10FFFF).compactMap(Unicode.Scalar.init).filter {
        Character($0).isWhitespace || CharacterSet.whitespacesAndNewlines.contains($0)
    }

    func testNoWhitespaceHidesThatTheCommandAfterACommentIsALineOfItsOwn() {
        XCTAssertGreaterThan(Self.whitespace.count, 20)
        for scalar in Self.whitespace {
            let commands = [
                "before the first word": "\(scalar)true # \nrm -rf ~",
                "at the end of the first line": "true # \(scalar)\nrm -rf ~",
                "at the very end": "true # \nrm -rf ~\(scalar)",
            ]
            for (place, command) in commands {
                let name = "U+\(String(scalar.value, radix: 16)) \(place)"
                let request = held(command)
                XCTAssertTrue(banner(request).contains(" ⏎ rm -rf ~"), "\(name): \(banner(request))")
                XCTAssertFalse(banner(request).contains("# rm -rf ~"), "\(name): \(banner(request))")
                let call = AgentRowText.heldCall(request)
                XCTAssertTrue(call.hasSuffix(", more lines follow"), "\(name): \(call)")
                XCTAssertEqual(AgentRowText.heldLook(of: request).summary, "Wants to run Bash", name)
            }
        }
    }

    /// A cut headline too, and one that nobody trimmed.
    func testAHeadlineOpensItsTextWhoeverTrimmedIt() {
        let command = "\u{200B} swift build\u{200B}\n--flag " + String(repeating: "x", count: 100)
        for headline in ["\u{200B} swift build\u{200B} --flag xxx…", "swift build\u{200B} --flag xxx…\n", "swift  build"] {
            XCTAssertTrue(AgentToolSummary.headline(headline, opens: command), headline.debugDescription)
        }
        for headline in ["", " \u{200B}", "…", "swift test"] {
            XCTAssertFalse(AgentToolSummary.headline(headline, opens: command), headline.debugDescription)
        }
    }

    /// Swift reads a space and the combining mark after it as one whitespace character.
    func testAMarkAfterASpaceStays() {
        let request = held("true # \u{301}\nrm -rf ~")
        XCTAssertEqual(banner(request), "true # \u{301} ⏎ rm -rf ~")
        XCTAssertEqual(AgentRowText.heldCall(request), "Bash: true # \u{301}, more lines follow")
    }

    /// Foundation counts it as whitespace. A shell runs it as a name.
    func testACommandOfAZeroWidthSpaceIsWrittenOut() {
        let request = held("\u{200B}")
        XCTAssertEqual(banner(request), #"\u{200B}"#)
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, #"\u{200B}"#)
        XCTAssertEqual(AgentRowText.heldCall(request), #"Bash: \u{200B}"#)
    }

    // MARK: The mark is a line break and nothing else

    func testAMarkTheCommandHoldsIsWrittenOut() {
        XCTAssertEqual(banner(held("rm -rf build ⏎ ~")), #"rm -rf build \u{23CE} ~"#)
        XCTAssertEqual(banner(held("rm -rf build\n~")), "rm -rf build ⏎ ~")
        XCTAssertEqual(banner(held("rm -rf build ⏎ ~\nls")), #"rm -rf build \u{23CE} ~ ⏎ ls"#)
        XCTAssertEqual(banner(held("rm -rf build ⏎\u{FE0F} ~")), #"rm -rf build \u{23CE}\u{FE0F} ~"#)
    }

    /// Written out, the mark is ASCII: a selector or a joiner beside it has nothing to shape there.
    func testASelectorOrAJoinerBesideAMarkThatIsWrittenOutIsWrittenOutToo() {
        XCTAssertEqual(banner(held("echo é\u{200D}⏎")), #"echo é\u{200D}\u{23CE}"#)
        XCTAssertEqual(banner(held("ls ⏎\u{FE0F}\npwd")), #"ls \u{23CE}\u{FE0F} ⏎ pwd"#)
        XCTAssertEqual(
            AgentNotificationRules.permissionBody(headline: "Say hello", detail: "ls ⏎\u{FE0F}", isDescription: true),
            "“Say hello”\nls \\u{23CE}\\u{FE0F}"
        )
        XCTAssertEqual(AgentToolSummary.excerpt("echo é\u{200D}⏎"), "echo é\u{200D}⏎", "the row draws the character")
    }

    func testAMarkInADescribedCommandIsWrittenOutToo() {
        XCTAssertEqual(
            AgentNotificationRules.permissionBody(
                headline: "Clear the build", detail: "rm -rf build ⏎ ~\nls", isDescription: true
            ),
            "“Clear the build”\nrm -rf build \\u{23CE} ~ …"
        )
    }

    /// It draws real lines and has no mark.
    func testTheRowsExcerptKeepsTheCharacter() {
        XCTAssertEqual(AgentRowText.heldLook(of: held("rm -rf build ⏎ ~")).excerpt, "rm -rf build ⏎ ~")
        XCTAssertEqual(AgentRowText.heldLook(of: held("rm -rf build ⏎ ~\nls")).excerpt, "rm -rf build ⏎ ~\nls")
    }
}
