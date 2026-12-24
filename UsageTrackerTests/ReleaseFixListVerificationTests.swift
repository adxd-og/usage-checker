import XCTest
@testable import Omelette

/// The 4.5 release's fix list (`release-4.5-fix-rulings.md`, § "Fixed now, by group"): the inputs its
/// rows name that the branch's own tests leave open. G1 row 9 (a call the helper cut), G2 P8 M3 (the
/// beta header's lower edge), G3 rows 29 (a linked settings file) and 47 (the floating window's line).
@MainActor
final class ReleaseFixListVerificationTests: XCTestCase {
    private let fm = FileManager.default
    private let cli = "/home/tester/Library/Application Support/UsageTracker/bin/omelette"
    private let now = Date(timeIntervalSince1970: 1_788_003_600)          // 11:40 UTC
    private var root: URL!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory
            .appendingPathComponent("ReleaseFixListVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    // MARK: - G1, row 9: "the row and the banner carry the notice"

    private var cutCall: String {
        let blanks = String(repeating: " ", count: AgentToolSummary.maxDetailLength)
        return #""tool_name":"Bash","tool_input":{"command":"\#(blanks)","_omelette_truncated":true}"#
    }

    /// The session after these hooks. No request id on the permission one: nothing holds it, so the
    /// needs-you banner is the only one there is (answering off, no known terminal; the same banner
    /// takes the place of Allow's when a hold runs out).
    private func session(after payloads: [String]) throws -> AgentSession {
        let store = AgentSessionStore(historyURL: root.appendingPathComponent("agent-sessions.jsonl"))
        for payload in payloads {
            store.apply(try AgentEventDecoder.decode(AgentFixture.envelope(payload: payload)), now: now)
        }
        return try XCTUnwrap(store.sessions.first)
    }

    private func assertSaysItWasCut(
        _ session: AgentSession, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(session.state, .needsYou, file: file, line: line)
        let banner = UsageNotifier.needsYouBanner(for: session).body
        XCTAssertTrue(banner.contains(AgentToolSummary.truncationNotice), "banner: \(banner)", file: file, line: line)
        let row = [
            AgentRowText.rowSubtitle(for: session, providerTab: false, now: now),
            AgentRowText.fullText(for: session, look: nil) ?? "",
        ].joined(separator: " | ")
        XCTAssertTrue(row.contains(AgentToolSummary.truncationNotice), "row: \(row)", file: file, line: line)
    }

    func testACutCallThatNothingHoldsSaysItWasCutOnTheBannerAndTheRow() throws {
        try assertSaysItWasCut(session(after: [
            AgentFixture.userPromptSubmit,
            AgentFixture.claude("PreToolUse", extra: cutCall),
            AgentFixture.claude("PermissionRequest", extra: cutCall),
        ]))
    }

    func testACutCallThatNothingHoldsDoesNotStandUnderTheCallBeforeIt() throws {
        try assertSaysItWasCut(session(after: [
            AgentFixture.userPromptSubmit,
            AgentFixture.preToolUseBash,
            AgentFixture.postToolUseBash,
            AgentFixture.claude("PreToolUse", extra: cutCall),
            AgentFixture.claude("PermissionRequest", extra: cutCall),
        ]))
    }

    // MARK: - G3, row 29: a settings file that is a link

    private let original = "{\"model\": \"opus\"}\n"

    /// `settings.json` in one folder of this test, leading to `dotfiles/claude.json` in another.
    private func linked(target: String? = "{\"model\": \"opus\"}\n") throws -> (link: URL, target: URL, folder: URL) {
        let folder = root.appendingPathComponent("dotfiles", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("claude.json")
        if let target { try Data(target.utf8).write(to: file) }
        let link = root.appendingPathComponent("settings.json")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: file.path)
        return (link, file, folder)
    }

    /// "Its target takes the new content atomically": a new file takes the old one's name. A second
    /// hard link to the old file sees whether it was written over instead.
    func testTheTargetOfALinkIsReplacedAndNotWrittenOver() throws {
        let files = try linked()
        let second = root.appendingPathComponent("second-name.json")
        try fm.linkItem(at: files.target, to: second)

        try StatusLineInstaller.install(settingsURL: files.link, cliPath: cli)

        XCTAssertEqual(StatusLineInstaller.status(settingsURL: files.target, cliPath: cli), .installed)
        XCTAssertEqual(String(decoding: try Data(contentsOf: second), as: UTF8.self), original)
    }

    func testATargetInAFolderThatCannotBeWrittenIsAnErrorThatLeavesNothingThere() throws {
        let files = try linked()
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: files.folder.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: files.folder.path) }

        XCTAssertThrowsError(try StatusLineInstaller.install(settingsURL: files.link, cliPath: cli))

        XCTAssertEqual(try fm.contentsOfDirectory(atPath: files.folder.path), ["claude.json"])
        XCTAssertEqual(String(decoding: try Data(contentsOf: files.target), as: UTF8.self), original)
        XCTAssertEqual(try? fm.destinationOfSymbolicLink(atPath: files.link.path), files.target.path)
    }

    // MARK: - G2, P8 M3: visible ASCII starts at U+0020

    func testTheControlCharacterJustUnderTheSpaceIsNotSent() {
        XCTAssertEqual(
            ClaudeOAuthProvider.sentBetaHeader(stored: "oauth\u{1F}2025"), SettingsStore.Defaults.anthropicBetaHeader
        )
    }

    // MARK: - G3, row 47: a window that never resets

    func testALastKnownHeroThatNeverResetsIsDatedToo() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let hero = Fixture.bucket(id: "five_hour", label: "Current session", percent: 37, kind: .session)
        let service = Fixture.snapshot(
            id: "antigravity", buckets: [hero], state: .notRunning, at: now.addingTimeInterval(-3_600)
        )
        XCTAssertEqual(hero.resetsAt, .distantFuture, "the fixture's window with no reset")

        XCTAssertEqual(
            FloatingMiniLayout.heroLine(
                for: service, hero: hero, now: now, calendar: utc, locale: Locale(identifier: "en_GB")
            ),
            "Last known 10:40"
        )
    }
}
