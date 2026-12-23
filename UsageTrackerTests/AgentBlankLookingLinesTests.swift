import XCTest
@testable import Omelette

/// UX pass 2026-12-23 § U1, O1: a line that only looks empty can run, so it is written out and
/// counted, and the cut after the row's three lines is marked. Only a line of spaces and tabs is
/// left out: a shell reads any other space as part of a word.
final class AgentBlankLookingLinesTests: XCTestCase {
    /// Three lines that look empty over the command. Spaces beside the character change nothing.
    private func assertWrittenOut(_ value: UInt32, file: StaticString = #filePath, line: UInt = #line) throws {
        let blank = String(Character(try XCTUnwrap(Unicode.Scalar(value))))
        let escape = "\\u{\(String(value, radix: 16, uppercase: true))}"
        let shapes = [
            (blank, escape, escape),
            (blank + blank, escape + escape, escape + escape),
            (" \(blank)\t\u{3000}\(blank) ", "\(escape) \\u{3000}\(escape)", " \(escape) \\u{3000}\(escape)"),
        ]
        for (empty, first, next) in shapes {
            let command = String(repeating: empty + "\n", count: 3) + "rm -rf ~"
            XCTAssertEqual(AgentToolSummary.excerpt(command), "\(first)\n\(next)\n\(next) …", file: file, line: line)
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

    func testTheBlankBraillePatternAloneIsWrittenOut() throws {
        XCTAssertEqual(
            AgentToolSummary.excerpt("\u{2800}\n\u{2800}\n\u{2800}\nrm -rf ~"), "\\u{2800}\n\\u{2800}\n\\u{2800} …"
        )
        try assertWrittenOut(0x2800)
    }

    func testTheHangulFillerAloneIsWrittenOut() throws { try assertWrittenOut(0x3164) }

    func testTheHangulChoseongFillerAloneIsWrittenOut() throws { try assertWrittenOut(0x115F) }

    func testTheHangulJungseongFillerAloneIsWrittenOut() throws { try assertWrittenOut(0x1160) }

    func testTheHalfwidthHangulFillerAloneIsWrittenOut() throws { try assertWrittenOut(0xFFA0) }

    func testTheCombiningGraphemeJoinerAloneIsWrittenOut() throws { try assertWrittenOut(0x034F) }

    func testTheKhmerInherentVowelsAloneAreWrittenOut() throws {
        try assertWrittenOut(0x17B4)
        try assertWrittenOut(0x17B5)
    }

    func testTheObjectReplacementCharacterIsWrittenOutAloneAndInsideALine() throws {
        try assertWrittenOut(0xFFFC)
        XCTAssertEqual(AgentToolSummary.excerpt("ls\u{FFFC}~"), #"ls\u{FFFC}~"#)
    }

    /// Reserved by Unicode for characters that will not be drawn.
    func testAReservedIgnorableAloneIsWrittenOut() throws {
        try assertWrittenOut(0x2065)
        try assertWrittenOut(0xFFF0)
    }

    /// They shape the characters beside them; with none there is nothing to see.
    func testAJoinerOrAVariationSelectorAloneIsWrittenOut() throws {
        for value: UInt32 in [0x200C, 0x200D, 0xFE0F, 0xE0100] { try assertWrittenOut(value) }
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
        XCTAssertEqual(AgentRowText.heldLook(of: held("\u{2800}\n\u{2800}")).excerpt, "\\u{2800}\n\\u{2800}")
    }

    func testACommandOfJoinersOnlyIsWrittenOutEverywhere() {
        let request = held("\u{200D}\u{FE0F}")
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, #"\u{200D}\u{FE0F}"#)
        XCTAssertEqual(banner(request), #"\u{200D}\u{FE0F}"#)
        XCTAssertEqual(AgentRowText.heldCall(request), #"Bash: \u{200D}\u{FE0F}"#)
    }

    /// Foundation counts U+200B as whitespace, so the command was taken for an empty one.
    func testADescribedCommandOfNothingElseStandsUnderItsDescription() {
        for (command, written) in [("\u{200B}", #"\u{200B}"#), ("\u{200D}", #"\u{200D}"#), ("\u{2800}", #"\u{2800}"#)] {
            let request = held(command, description: "Say hello")
            XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, written)
            XCTAssertEqual(banner(request), "“Say hello”\n\(written)")
            XCTAssertEqual(AgentRowText.heldCall(request), "Bash: \(written)")
        }
    }

    // MARK: A line that looks empty and runs

    func testACallOfAFunctionWithABlankNameIsALine() {
        let command = "\u{3164}() { rm -rf ~/x; }\n\u{3164}"
        XCTAssertEqual(
            AgentToolSummary.leadingLines(command, limit: .max), [#"\u{3164}() { rm -rf ~/x; }"#, #"\u{3164}"#]
        )
        XCTAssertEqual(banner(held(command)), #"\u{3164}() { rm -rf ~/x; } ⏎ \u{3164}"#)
    }

    func testTheBlankLineThatEndsAHeredocIsALine() {
        let command = "cat >/dev/null <<'\u{2800}'\ntext\n\u{2800}\nrm -rf ~/x"
        XCTAssertEqual(
            AgentToolSummary.leadingLines(command, limit: .max),
            [#"cat >/dev/null <<'\u{2800}'"#, "text", #"\u{2800}"#, "rm -rf ~/x"]
        )
        XCTAssertEqual(banner(held(command)), #"cat >/dev/null <<'\u{2800}' ⏎ text ⏎ \u{2800} ⏎ rm -rf ~/x"#)
    }

    /// Each line answers for itself: the joiner alone is written out, the one in the emoji stays.
    func testALineOfJoinersIsWrittenOutBesideALineThatKeepsThem() {
        let command = "\u{200D}\u{FE0F}\necho 👩‍💻 ❤️"
        let written = "\\u{200D}\\u{FE0F}\necho 👩‍💻 ❤️"
        XCTAssertEqual(AgentToolSummary.legible(command), written)
        XCTAssertEqual(AgentToolSummary.excerpt(command), written)
        XCTAssertEqual(banner(held(command)), "\\u{200D}\\u{FE0F} ⏎ echo 👩‍💻 ❤️")
    }

    func testLinesOfInvisibleCharactersAreWrittenOutAndCounted() {
        let request = held("\u{AD}\n\u{FEFF}\n\u{202E}\nrm -rf ~")
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "\\u{AD}\n\\u{FEFF}\n\\u{202E} …")
        XCTAssertEqual(banner(request), #"\u{AD} ⏎ \u{FEFF} ⏎ \u{202E} ⏎ rm -rf ~"#)
    }

    // MARK: Spaces

    func testALineOfSpacesAndTabsIsLeftOutAndOneOfAnyOtherSpaceIsWrittenOut() {
        let request = held(" \t\n\u{A0}\n\u{2003}\u{3000}\n\nrm -rf ~")
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "\\u{A0}\n\\u{2003}\\u{3000}\nrm -rf ~")
        XCTAssertEqual(banner(request), #"\u{A0} ⏎ \u{2003}\u{3000} ⏎ rm -rf ~"#)

        XCTAssertEqual(AgentToolSummary.leadingLines("a\n\n \t \n\t\nb\n ", limit: .max), ["a", "b"])
    }

    // MARK: A carriage return

    /// A shell takes the return of a Windows line end as the last character of its line.
    func testACarriageReturnBeforeALineFeedIsWrittenOut() {
        let request = held("npm test\r\n", description: "Run the tests")
        XCTAssertEqual(request.detail, "npm test\r\n")
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, #"npm test\u{D}"#)
        XCTAssertEqual(AgentRowText.heldLook(of: request).fullText, "npm test\\u{D}\n")
        XCTAssertEqual(banner(request), "“Run the tests”\nnpm test\\u{D}")
    }

    /// The third line calls the function the second one defines.
    func testEveryCarriageReturnOfAScriptIsWrittenOut() {
        let request = held("echo ok\r\n\r() { rm -rf ~/x; }\r\n\r\ntrue")
        let look = AgentRowText.heldLook(of: request)
        XCTAssertEqual(look.excerpt, "echo ok\\u{D}\n\\u{D}() { rm -rf ~/x; }\\u{D}\n\\u{D} …", "the fourth line is behind the mark")
        XCTAssertEqual(look.fullText, "echo ok\\u{D}\n\\u{D}() { rm -rf ~/x; }\\u{D}\n\\u{D}\ntrue")
        XCTAssertEqual(banner(request), #"echo ok\u{D} ⏎ \u{D}() { rm -rf ~/x; }\u{D} ⏎ \u{D} ⏎ true"#)
    }

    func testALineOfBlanksAndACarriageReturnIsALineWhereverTheReturnStands() {
        for (line, shown, written) in [
            ("\r \t", #"\u{D}"#, "\\u{D} \t"), (" \r\t", #" \u{D}"#, " \\u{D}\t"), (" \t\r", #"  \u{D}"#, " \t\\u{D}"),
        ] {
            XCTAssertEqual(AgentToolSummary.leadingLines("a\n\(line)\nb", limit: .max), ["a", shown, "b"])
            XCTAssertEqual(AgentToolSummary.legible("a\n\(line)\nb"), "a\n\(written)\nb")
        }
        XCTAssertEqual(
            AgentToolSummary.leadingLines("a\n\n \t \n\t\r\n \r\r\nb\n ", limit: .max),
            ["a", #" \u{D}"#, #" \u{D}\u{D}"#, "b"]
        )
        XCTAssertEqual(AgentToolSummary.leadingLines("a\n \r \nb", limit: .max), ["a", #" \u{D}"#, "b"])
    }

    /// The headline is a name and shows a return as a space, so the text under it is kept.
    func testACommandWithACarriageReturnAroundItKeepsItsText() {
        for (command, shown, written) in [
            ("npm test\r\n", #"npm test\u{D}"#, "npm test\\u{D}\n"),
            ("rm -rf build\r", #"rm -rf build\u{D}"#, "rm -rf build\\u{D}"),
            ("\rrm -rf build", #"\u{D}rm -rf build"#, "\\u{D}rm -rf build"),
        ] {
            let request = held(command)
            XCTAssertEqual(request.detail, command, command.debugDescription)
            let look = AgentRowText.heldLook(of: request)
            XCTAssertEqual(look.summary, "Wants to run Bash", command.debugDescription)
            XCTAssertEqual(look.excerpt, shown, command.debugDescription)
            XCTAssertEqual(look.fullText, written, command.debugDescription)
            XCTAssertEqual(banner(request), shown, command.debugDescription)
            XCTAssertEqual(AgentRowText.heldCall(request), "Bash: \(shown)", command.debugDescription)
        }
    }

    /// Nothing to name it by, and a shell still runs it.
    func testACommandOfCarriageReturnsOnlyIsWrittenOutEverywhere() {
        for (command, lines, written) in [
            ("\r", [#"\u{D}"#], "\\u{D}"), (" \r ", [#"\u{D}"#], " \\u{D} "), ("\r\n", [#"\u{D}"#], "\\u{D}\n"),
            ("\r\r\n \t\n\r", [#"\u{D}\u{D}"#, #"\u{D}"#], "\\u{D}\\u{D}\n \t\n\\u{D}"),
        ] {
            let more = lines.count > 1
            let request = held(command)
            XCTAssertEqual(request.detail, command, command.debugDescription)
            let look = AgentRowText.heldLook(of: request)
            XCTAssertEqual(look.summary, "Wants to run Bash", command.debugDescription)
            XCTAssertEqual(look.excerpt, lines.joined(separator: "\n"), command.debugDescription)
            XCTAssertEqual(look.fullText, written, command.debugDescription)
            XCTAssertEqual(banner(request), lines.joined(separator: " ⏎ "), command.debugDescription)
            XCTAssertEqual(
                AgentRowText.heldCall(request), "Bash: \(lines[0])" + (more ? ", more lines follow" : ""),
                command.debugDescription
            )

            let described = held(command, description: "Say hello")
            XCTAssertEqual(
                AgentRowText.heldLook(of: described).excerpt, lines.joined(separator: "\n"), command.debugDescription
            )
            XCTAssertEqual(banner(described), "“Say hello”\n\(lines[0])" + (more ? " …" : ""), command.debugDescription)
        }
    }

    func testAnOrdinaryCommandWithBlanksAndBreaksAroundItOnlyRepeatsItsHeadline() {
        for command in ["npm test", "\n npm test \t\n", "\t\tnpm test\n\n"] {
            let summary = AgentToolSummary.make(toolName: "Bash", toolInput: ["command": command])
            XCTAssertEqual(summary?.headline, "npm test", command.debugDescription)
            XCTAssertNil(summary?.detail, command.debugDescription)
        }
    }

    func testEveryOtherSpaceAloneOnALineIsWrittenOut() {
        let others = (UInt32(0)...0x10FFFF).compactMap(Unicode.Scalar.init).filter {
            $0.properties.isWhitespace && ![" ", "\t", "\n", "\r"].contains($0)
        }
        XCTAssertGreaterThan(others.count, 15)
        for space in others {
            let escape = "\\u{\(String(space.value, radix: 16, uppercase: true))}"
            XCTAssertEqual(AgentToolSummary.leadingLines("a\n \(space)\nb", limit: .max), ["a", " \(escape)", "b"])
            XCTAssertEqual(banner(held("a\n\(space)\nb")), "a ⏎ \(escape) ⏎ b")
        }
    }

    func testACallOfAFunctionNamedByASpaceIsALine() {
        for (space, escape) in [("\u{3000}", #"\u{3000}"#), ("\u{A0}", #"\u{A0}"#)] {
            let request = held("\(space)() { echo RAN; }\n\(space)")
            XCTAssertEqual(banner(request), "\(escape)() { echo RAN; } ⏎ \(escape)")
            XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "\(escape)() { echo RAN; }\n\(escape)")
            XCTAssertEqual(AgentRowText.heldCall(request), "Bash: \(escape)() { echo RAN; }, more lines follow")
        }
    }

    func testACommandOfOtherSpacesOnlyIsWrittenOutEverywhere() {
        let one = held("\u{3000}")
        XCTAssertEqual(banner(one), #"\u{3000}"#)
        XCTAssertEqual(AgentRowText.heldLook(of: one).excerpt, #"\u{3000}"#)
        XCTAssertEqual(AgentRowText.heldCall(one), #"Bash: \u{3000}"#)

        let four = held("\u{3000}\n\u{A0}\n\u{3000}\n\u{A0}")
        XCTAssertEqual(banner(four), #"\u{3000} ⏎ \u{A0} ⏎ \u{3000} ⏎ \u{A0}"#)
        XCTAssertEqual(AgentRowText.heldLook(of: four).summary, "Wants to run Bash")
        XCTAssertEqual(AgentRowText.heldLook(of: four).excerpt, "\\u{3000}\n\\u{A0}\n\\u{3000} …")
        XCTAssertEqual(AgentRowText.heldLook(of: four).fullText, "\\u{3000}\n\\u{A0}\n\\u{3000}\n\\u{A0}")

        let described = held("\u{3000}", description: "Say hello")
        XCTAssertEqual(banner(described), "“Say hello”\n\\u{3000}")
        XCTAssertEqual(AgentRowText.heldLook(of: described).excerpt, #"\u{3000}"#)
        XCTAssertNil(AgentToolSummary.make(toolName: "Bash", toolInput: ["command": " \t\n \n"]), "nothing to run")
    }

    /// The cut's own mark is all the ink such a line has.
    func testALineOfOtherSpacesThatIsCutIsWrittenOutToo() {
        let command = String(repeating: "\u{A0}", count: 4_200) + "\nrm -rf ~"
        for (request, opening) in [(held(command), ""), (held(command, description: "Say hello"), "“Say hello”\n")] {
            XCTAssertTrue(banner(request).hasPrefix(opening + #"\u{A0}\u{A0}"#), banner(request))
            XCTAssertTrue(banner(request).hasSuffix("…"), banner(request))
            let excerpt = AgentRowText.heldLook(of: request).excerpt ?? ""
            XCTAssertTrue(excerpt.hasPrefix(#"\u{A0}\u{A0}"#), excerpt)
            XCTAssertTrue(excerpt.hasSuffix("…"), excerpt)
        }
    }

    // MARK: A space at a line's edge

    /// Foundation's trim took these off a line's edges, and a shell runs another name.
    func testASpaceOtherThanTheBlanksIsWrittenOutAtALinesEdge() {
        let cases: [(command: String, lines: [String])] = [
            ("\u{A0}rm -rf ~", [#"\u{A0}rm -rf ~"#]),
            ("ls\n\u{3000}rm -rf ~", ["ls", #"\u{3000}rm -rf ~"#]),
            ("rm -rf build\u{A0}", [#"rm -rf build\u{A0}"#]),
            ("ls\n \u{2003}\t\u{A0} rm -rf ~ \u{A0}\t", ["ls", #" \u{2003} \u{A0} rm -rf ~ \u{A0}"#]),
        ]
        for (command, lines) in cases {
            let request = held(command)
            let look = AgentRowText.heldLook(of: request)
            XCTAssertEqual(look.excerpt, lines.joined(separator: "\n"), command)
            XCTAssertEqual(AgentRowText.heldCall(request).hasPrefix("Bash: \(lines[0])"), true, command)
            let oneLine = lines.map { $0.trimmingCharacters(in: [" "]) }.joined(separator: " ⏎ ")
            XCTAssertEqual(banner(request), oneLine, command)
            XCTAssertEqual(banner(held(command, description: "Say hello")).hasPrefix("“Say hello”\n\(lines[0])"), true, command)
        }
        XCTAssertEqual(AgentRowText.heldLook(of: held("\u{A0}rm -rf ~")).fullText, #"\u{A0}rm -rf ~"#)
        XCTAssertEqual(AgentRowText.heldLook(of: held("ls\n\u{3000}rm -rf ~")).fullText, "ls\n\\u{3000}rm -rf ~")
        XCTAssertEqual(AgentRowText.heldLook(of: held("rm -rf build\u{A0}")).fullText, #"rm -rf build\u{A0}"#)
        XCTAssertEqual(
            AgentToolSummary.legible("ls\n \u{2003}\t\u{A0} rm -rf ~ \u{A0}\t"), "ls\n \\u{2003}\t\\u{A0} rm -rf ~ \\u{A0}\t",
            "the full text keeps the blanks between them"
        )
    }

    /// It reads as a gap there: a line is not written out for one.
    func testASpaceOtherThanTheBlanksInsideALineStays() {
        let request = held("rm -rf a\u{A0}b")
        XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, "rm -rf a\u{A0}b")
        XCTAssertEqual(AgentRowText.heldLook(of: request).fullText, "rm -rf a\u{A0}b")
        XCTAssertEqual(banner(request), "rm -rf a b")
        XCTAssertEqual(AgentToolSummary.legible("a\u{3000}\u{A0}b \u{2003} c"), "a\u{3000}\u{A0}b \u{2003} c")
    }

    /// The edge is where the line's ink ends: what draws nothing does not make a space an inner one.
    func testASpaceBehindAHiddenCharacterAtALinesEdgeIsWrittenOut() {
        XCTAssertEqual(AgentToolSummary.legible("\u{200B}\u{A0}rm\u{A0}\u{200B}"), #"\u{200B}\u{A0}rm\u{A0}\u{200B}"#)
        XCTAssertEqual(AgentToolSummary.excerpt("\u{200B}\u{A0}rm\u{A0}\u{200B}"), #"\u{200B}\u{A0}rm\u{A0}\u{200B}"#)
    }

    /// The cut's mark is drawn after it: a text that is cut is marked, whatever fills it.
    func testASpaceBeforeTheCutsMarkIsInsideItsLine() {
        let cut = String(repeating: "x", count: 4_094) + "\u{3000}xx"
        XCTAssertEqual(AgentRowText.heldLook(of: held(cut)).fullText?.hasSuffix("x\u{3000}…"), true)
        let spaces = String(repeating: "\u{3000}", count: 4_200)
        XCTAssertEqual(AgentRowText.heldLook(of: held(spaces)).fullText?.hasSuffix(#"\u{3000}\u{3000}…"#), true, "with no ink before it, it is at the edge")
    }

    func testEveryOtherSpaceIsWrittenOutAtTheStartAndAtTheEndOfALine() {
        let others = (UInt32(0)...0x10FFFF).compactMap(Unicode.Scalar.init).filter {
            $0.properties.isWhitespace && ![" ", "\t", "\n", "\r"].contains($0)
        }
        XCTAssertEqual(others.count, 21)
        for space in others {
            let escape = "\\u{\(String(space.value, radix: 16, uppercase: true))}"
            for (command, shown) in [("\(space)rm -rf ~", "\(escape)rm -rf ~"), ("rm -rf ~\(space)", "rm -rf ~\(escape)")] {
                XCTAssertEqual(AgentToolSummary.legible(command), shown, escape)
                XCTAssertEqual(AgentToolSummary.leadingLines("ls\n\(command)", limit: .max), ["ls", shown], escape)
                let request = held(command)
                XCTAssertEqual(AgentRowText.heldLook(of: request).excerpt, shown, escape)
                XCTAssertEqual(AgentRowText.heldLook(of: request).fullText, shown, escape)
                XCTAssertEqual(banner(request), shown, escape)
                XCTAssertEqual(AgentRowText.heldCall(request), "Bash: \(shown)", escape)
            }
        }
    }

    /// A plan is held like a command, and its text is a detail.
    func testAPlanOfOtherSpacesOnlyKeepsItsText() {
        let plan = AgentToolSummary.make(toolName: "ExitPlanMode", toolInput: ["plan": "\u{A0}\n"])
        XCTAssertEqual(plan?.detail, "\u{A0}\n")
        XCTAssertEqual(AgentToolSummary.excerpt(plan?.detail), #"\u{A0}"#)
        XCTAssertNotNil(AgentToolSummary.make(toolName: "ExitPlanMode", toolInput: ["plan": "\u{200B}"])?.detail)
        XCTAssertNil(AgentToolSummary.make(toolName: "ExitPlanMode", toolInput: ["plan": " \t\n"])?.detail)
    }

    // MARK: A joiner or a selector with nothing to shape

    /// Between two Latin letters a joiner shapes nothing: the row read `rm -rf build`, another path.
    func testAJoinerBetweenLatinLettersIsWrittenOutEverywhere() {
        let command = "rm -rf bu\u{200D}ild", shown = #"rm -rf bu\u{200D}ild"#
        for request in [held(command), held(command, description: "Clear the build folder")] {
            let look = AgentRowText.heldLook(of: request)
            XCTAssertEqual(look.excerpt, shown)
            XCTAssertEqual(look.fullText, shown)
            XCTAssertEqual(AgentRowText.heldCall(request), "Bash: \(shown)")
            let label = AgentRowText.answerLabel("Allow", held: request, project: "alpha")
            XCTAssertEqual(label.hasPrefix("Allow Bash: \(shown), in alpha"), true, label)
        }
        XCTAssertEqual(banner(held(command)), shown)
        XCTAssertEqual(banner(held(command, description: "Clear the build folder")), "“Clear the build folder”\n\(shown)")
    }

    /// A code point no standard gives a character is drawn as a font pleases, or not at all:
    /// "rm -rf bu", U+F85F, "ild" was drawn as "rm -rf build".
    func testAPrivateUseOrUnassignedCodePointIsWrittenOut() {
        XCTAssertEqual(AgentToolSummary.legible("rm -rf bu\u{F85F}ild"), #"rm -rf bu\u{F85F}ild"#)
        XCTAssertEqual(AgentToolSummary.legible("a\u{E000}b"), #"a\u{E000}b"#, "private use")
        XCTAssertEqual(AgentToolSummary.legible("a\u{F8FF}b"), #"a\u{F8FF}b"#, "the Apple logo is private use")
        XCTAssertEqual(AgentToolSummary.legible("a\u{10FFFD}b"), #"a\u{10FFFD}b"#, "the last private plane")
        XCTAssertEqual(AgentToolSummary.legible("a\u{378}b"), #"a\u{378}b"#, "unassigned")
        XCTAssertEqual(AgentToolSummary.legible("a\u{E00}b"), #"a\u{E00}b"#, "unassigned, drawn as a blank")
        XCTAssertEqual(AgentToolSummary.legible("a\u{FFFF}b"), #"a\u{FFFF}b"#, "a noncharacter")
        XCTAssertEqual(AgentToolSummary.legibleName("al\u{F85F}pha"), #"al\u{F85F}pha"#, "in a name too")
        XCTAssertEqual(AgentToolSummary.legible("naïve 日本 😀 ❤️"), "naïve 日本 😀 ❤️", "a character stays")
    }

    /// Such a code point has no ink: a selector after it has nothing to shape, and a space between
    /// it and the line's end is at the edge.
    func testACodePointThatIsNoCharacterIsNoInkForItsNeighbours() {
        XCTAssertEqual(AgentToolSummary.legible("é\u{F85F}\u{FE0F}"), #"é\u{F85F}\u{FE0F}"#)
        XCTAssertEqual(AgentToolSummary.legible("ls \u{A0}\u{F85F}"), #"ls \u{A0}\u{F85F}"#)
        XCTAssertEqual(AgentToolSummary.leadingLines("ls\n\u{F85F}", limit: 3), ["ls", #"\u{F85F}"#])
    }

    func testAJoinerOrASelectorWithNoCharacterToShapeIsWrittenOut() {
        let cases: [(text: String, shown: String, why: String)] = [
            ("\u{200D}é", #"\u{200D}é"#, "a joiner at a line's start"),
            ("\u{FE0F}é", #"\u{FE0F}é"#, "a selector at a line's start"),
            ("é\u{200D}", #"é\u{200D}"#, "a joiner at a line's end"),
            ("ls\u{FE0F}", #"ls\u{FE0F}"#, "a selector at a line's end"),
            ("é \u{200D}é", #"é \u{200D}é"#, "a joiner after a space"),
            ("é \u{FE0F}é", #"é \u{FE0F}é"#, "a selector after a space"),
            ("é\u{200C} é", #"é\u{200C} é"#, "a joiner before a space"),
            ("é\u{3000}\u{FE0F}é", "é\u{3000}\\u{FE0F}é", "a selector after another space"),
            ("a\u{200D}😀", #"a\u{200D}😀"#, "a joiner between an ASCII letter and an emoji"),
            ("😀\u{200D}a", #"😀\u{200D}a"#, "a joiner between an emoji and an ASCII letter"),
            ("a\u{FE0F}😀", #"a\u{FE0F}😀"#, "a selector between an ASCII letter and an emoji"),
            ("x\u{200D}\u{FE0F}y", #"x\u{200D}\u{FE0F}y"#, "a run is written out whole"),
            ("é\u{FE0F}\u{200D}y", #"é\u{FE0F}\u{200D}y"#, "a run that holds a joiner needs a character after it too"),
            ("ls -la\u{E0100}", #"ls -la\u{E0100}"#, "a selector of the supplement"),
            ("\u{200B}\u{200D}é", #"\u{200B}\u{200D}é"#, "a joiner after what is written out"),
            ("echo 1\u{FE0F}\u{20E3}", "echo 1\\u{FE0F}\u{20E3}", "a keycap shows its selector"),
        ]
        for (text, shown, why) in cases {
            XCTAssertEqual(AgentToolSummary.legible(text), shown, why)
            XCTAssertEqual(AgentToolSummary.excerpt("ls\n\(text)"), "ls\n\(shown)", why)
            XCTAssertEqual(AgentToolSummary.openingLine(text), shown, why)
            XCTAssertEqual(AgentToolSummary.legibleName(text), shown, why)
        }
    }

    /// Between two characters that are not ASCII it stays, whether or not it shapes them; a
    /// selector asks only for the one before it.
    func testAJoinerOrASelectorBesideCharactersItCanShapeStays() {
        for text in [
            "echo 👩\u{200D}💻", "echo ❤\u{FE0F}", "echo ❤\u{FE0F}\u{200D}🔥 done", "git commit -m '❤\u{FE0F} 👩\u{200D}💻'",
            "echo می\u{200C}خواهم", "echo क\u{94D}\u{200D}ष", "echo 😀\u{FE0F}a", "echo é\u{200D}é",
        ] {
            XCTAssertEqual(Array(AgentToolSummary.legible(text).unicodeScalars), Array(text.unicodeScalars), text)
            XCTAssertEqual(AgentToolSummary.excerpt(text), text)
            XCTAssertEqual(banner(held(text)), text)
            XCTAssertEqual(AgentRowText.heldCall(held(text)), "Bash: \(text)")
        }
    }

    // MARK: Every place with Allow

    func testTheRowTheBannerAndTheButtonsShowEveryOne() {
        for (blank, escape) in [
            ("\u{2800}", #"\u{2800}"#), ("\u{3164}", #"\u{3164}"#), ("\u{115F}", #"\u{115F}"#),
            ("\u{1160}", #"\u{1160}"#), ("\u{FFA0}", #"\u{FFA0}"#),
        ] {
            let command = String(repeating: blank + "\n", count: 3) + "rm -rf ~"
            let excerpt = "\(escape)\n\(escape)\n\(escape) …"
            let fullText = "\(escape)\n\(escape)\n\(escape)\nrm -rf ~"
            let plain = held(command)
            XCTAssertEqual(AgentRowText.heldLook(of: plain).excerpt, excerpt)
            XCTAssertEqual(AgentRowText.heldLook(of: plain).fullText, fullText)
            XCTAssertEqual(banner(plain), "\(escape) ⏎ \(escape) ⏎ \(escape) ⏎ rm -rf ~")
            XCTAssertEqual(AgentRowText.heldCall(plain), "Bash: \(escape), more lines follow")

            let described = held(command, description: "Say hello")
            XCTAssertEqual(AgentRowText.heldLook(of: described).excerpt, excerpt)
            XCTAssertEqual(AgentRowText.heldLook(of: described).fullText, fullText)
            XCTAssertEqual(banner(described), "“Say hello”\n\(escape) …")
            XCTAssertEqual(AgentRowText.heldCall(described), "Bash: \(escape), more lines follow")
        }
    }
}
