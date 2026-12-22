import XCTest
@testable import Omelette

/// Every spelling the tool answers to. Parsing is pure, so the whole surface is here
/// rather than in a shell script nobody runs.
final class CLICommandTests: XCTestCase {
    func testNoArgumentsPrintsTheUsageText() {
        XCTAssertEqual(CLICommand.parse([]), .help)
    }

    func testHelpAndVersionHaveTheThreeSpellingsPeopleTry() {
        for argument in ["help", "--help", "-h"] {
            XCTAssertEqual(CLICommand.parse([argument]), .help, argument)
        }
        for argument in ["version", "--version", "-v"] {
            XCTAssertEqual(CLICommand.parse([argument]), .version, argument)
        }
    }

    func testStatusAndItsOneOption() {
        XCTAssertEqual(CLICommand.parse(["status"]), .status(json: false))
        XCTAssertEqual(CLICommand.parse(["status", "--json"]), .status(json: true))
    }

    func testStatusLineDefaultsToClaudeAndTakesAProvider() {
        XCTAssertEqual(CLICommand.parse(["statusline"]), .statusLine(provider: "claude", colour: true))
        XCTAssertEqual(
            CLICommand.parse(["statusline", "--provider", "codex"]), .statusLine(provider: "codex", colour: true)
        )
    }

    /// The context bar is coloured for the status bar it was written for. A line going
    /// into a file, a log, or a bar that prints escape codes verbatim asks for none.
    func testStatusLineTakesNoColorInEitherOrder() {
        XCTAssertEqual(CLICommand.parse(["statusline", "--no-color"]), .statusLine(provider: "claude", colour: false))
        XCTAssertEqual(
            CLICommand.parse(["statusline", "--no-color", "--provider", "codex"]),
            .statusLine(provider: "codex", colour: false)
        )
        XCTAssertEqual(
            CLICommand.parse(["statusline", "--provider", "codex", "--no-color"]),
            .statusLine(provider: "codex", colour: false)
        )
    }

    func testAProviderFlagWithNothingAfterItIsAUsageError() {
        XCTAssertEqual(
            CLICommand.parse(["statusline", "--provider"]),
            .usageError("`--provider` needs a provider id, for example `--provider codex`")
        )
        XCTAssertEqual(
            CLICommand.parse(["statusline", "--provider", "--json"]),
            .usageError("`--provider` needs a provider id, for example `--provider codex`")
        )
    }

    func testMCPTakesNothing() {
        XCTAssertEqual(CLICommand.parse(["mcp"]), .mcp)
        XCTAssertEqual(CLICommand.parse(["mcp", "--port", "80"]), .usageError("`mcp` takes no options: --port"))
    }

    func testAnUnknownCommandOrOptionSaysWhichOne() {
        XCTAssertEqual(CLICommand.parse(["stats"]), .usageError("Unknown command: stats"))
        XCTAssertEqual(CLICommand.parse(["status", "--verbose"]), .usageError("Unknown option for `status`: --verbose"))
        XCTAssertEqual(CLICommand.parse(["statusline", "-p", "codex"]), .usageError("Unknown option for `statusline`: -p"))
    }

    /// The four messages that repeat an argument: an escape, a C1 control and a bidi override
    /// in it do not reach the terminal, the rest does, and the message says so
    /// (spec 2026-12-23 backlog closure § P4, item 5).
    func testAnErrorThatRepeatsAnArgumentIsSafeToPrint() {
        let argument = "--x\u{1B}[2J\u{9B}31m\u{202E}y"
        let shown = "--x[2J31my (invisible characters removed)"

        XCTAssertEqual(CLICommand.parse([argument]), .usageError("Unknown command: \(shown)"))
        XCTAssertEqual(CLICommand.parse(["mcp", argument]), .usageError("`mcp` takes no options: \(shown)"))
        XCTAssertEqual(CLICommand.parse(["status", argument]), .usageError("Unknown option for `status`: \(shown)"))
        XCTAssertEqual(CLICommand.parse(["statusline", argument]), .usageError("Unknown option for `statusline`: \(shown)"))
    }

    /// An argument that shows nothing is a question mark; an empty one stays empty, as it was.
    func testAnArgumentWithNothingVisibleReadsAsAQuestionMark() {
        XCTAssertEqual(
            CLICommand.parse(["\u{202E}\u{200B}"]), .usageError("Unknown command: ? (invisible characters removed)")
        )
        XCTAssertEqual(CLICommand.parse(["status", ""]), .usageError("Unknown option for `status`: "))
    }

    /// `brioche "status "` is not `status`, and the message must not name the word it knows.
    func testACommandOffByASpaceSaysSo() {
        XCTAssertEqual(
            CLICommand.parse(["status "]), .usageError("Unknown command: status (invisible characters removed)")
        )
    }

    func testTheUsageTextNamesEveryCommand() {
        for command in ["status", "statusline", "mcp", "--version", "--help", "--no-color"] {
            XCTAssertTrue(CLIText.usage.contains(command), "usage text forgot \(command)")
        }
        XCTAssertTrue(CLIText.usage.contains("status.json"))
    }

    /// Half of what the line now shows comes from Claude Code's stdin, and nothing but
    /// the help text says so.
    func testTheUsageTextSaysWhereTheModelAndTheBarComeFrom() {
        XCTAssertTrue(CLIText.usage.contains("model"), CLIText.usage)
        XCTAssertTrue(CLIText.usage.contains("context"), CLIText.usage)
    }

    func testTheExitCodesAreTheOnesDocumented() {
        XCTAssertEqual(CLIText.noDataExitCode, 2)
        XCTAssertEqual(CLIText.usageExitCode, 64, "EX_USAGE from sysexits(3)")
    }
}
