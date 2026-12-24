import XCTest
@testable import Omelette

/// A settings file that is a symbolic link, as a dotfiles folder leaves it (4.5 fix list, 29): the
/// installers write through the link, which stays a link, and the one-time safety copy beside it is a
/// regular file. Real files and links in a temp directory; the calls are the installers' own.
final class SettingsFileLinkTests: XCTestCase {
    private let fm = FileManager.default
    private let cli = "/Users/tester/Library/Application Support/UsageTracker/bin/omelette"
    private let helper = "/Users/tester/Library/Application Support/UsageTracker/bin/omelette-hook"
    private let original = "{\"model\": \"opus\"}\n"

    private var root: URL!
    /// The folder Claude Code reads, where the link is.
    private var home: URL!
    /// The person's own folder, where the link leads.
    private var dotfiles: URL!
    private var link: URL!
    private var target: URL!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("SettingsFileLinkTests-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        dotfiles = root.appendingPathComponent("dotfiles", isDirectory: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        try fm.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        link = home.appendingPathComponent("settings.json")
        target = dotfiles.appendingPathComponent("claude.json")
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    private func makeLink(_ url: URL, to destination: String) throws {
        try fm.createSymbolicLink(atPath: url.path, withDestinationPath: destination)
    }

    private func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url)
    }

    private func text(at url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    private func type(of url: URL) throws -> FileAttributeType? {
        try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
    }

    private func names(in folder: URL) throws -> [String] {
        try fm.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func installStatusLine() throws {
        try StatusLineInstaller.install(settingsURL: link, cliPath: cli)
    }

    /// The link leads where it led, and the file it leads to is a regular one that holds our status line.
    private func assertWrittenThrough(
        to destination: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        XCTAssertEqual(try type(of: link), .typeSymbolicLink, "the link stays a link", file: file, line: line)
        XCTAssertEqual(try? fm.destinationOfSymbolicLink(atPath: link.path), destination, file: file, line: line)
        XCTAssertEqual(try type(of: target), .typeRegular, file: file, line: line)
        XCTAssertEqual(StatusLineInstaller.status(settingsURL: target, cliPath: cli), .installed, file: file, line: line)
    }

    // MARK: - Through the link

    func testALinkStaysALinkAndItsTargetTakesTheNewContent() throws {
        try write(original, to: target)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        try makeLink(link, to: target.path)

        try installStatusLine()

        try assertWrittenThrough(to: target.path)
        XCTAssertEqual(try SettingsFile.readJSON(target)["model"] as? String, "opus", "the person's own key is kept")
        XCTAssertEqual(try fm.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try names(in: home), ["settings.json", "settings.json.omelette-backup"], "no temp file is left")
        XCTAssertEqual(try names(in: dotfiles), ["claude.json"], "no temp file is left, and no copy of ours")
    }

    func testTheSafetyCopyOfALinkIsARegularFileThatASecondWriteLeavesAlone() throws {
        try write(original, to: target)
        try makeLink(link, to: target.path)
        let backup = SettingsFile.backupURL(for: link)

        try installStatusLine()
        XCTAssertEqual(try type(of: backup), .typeRegular)
        XCTAssertEqual(try text(at: backup), original)

        try StatusLineInstaller.remove(settingsURL: link, cliPath: cli)
        XCTAssertEqual(StatusLineInstaller.status(settingsURL: target, cliPath: cli), .notInstalled, "the second write landed")
        XCTAssertEqual(try type(of: link), .typeSymbolicLink)
        XCTAssertEqual(try type(of: backup), .typeRegular)
        XCTAssertEqual(try text(at: backup), original)
    }

    /// Codex's config goes through the text half of `SettingsFile`.
    func testALinkedCodexConfigIsWrittenThroughTheLinkToo() throws {
        let config = home.appendingPathComponent("config.toml")
        let linked = dotfiles.appendingPathComponent("codex.toml")
        try write("model = \"gpt\"\n", to: linked)
        try makeLink(config, to: linked.path)

        try AgentHooksInstaller.installCodex(configURL: config, helperPath: helper)
        try MCPInstaller.installCodex(configURL: config, cliPath: cli)

        XCTAssertEqual(try type(of: config), .typeSymbolicLink)
        XCTAssertEqual(AgentHooksInstaller.codexStatus(configURL: linked, helperPath: helper), .installed)
        XCTAssertEqual(MCPInstaller.codexStatus(configURL: linked, cliPath: cli), .installed)
        XCTAssertEqual(try type(of: SettingsFile.backupURL(for: config)), .typeRegular)
        XCTAssertEqual(try text(at: SettingsFile.backupURL(for: config)), "model = \"gpt\"\n")
        XCTAssertEqual(try names(in: dotfiles), ["codex.toml"])
    }

    // MARK: - Where a link leads

    func testARelativeLinkLeadsFromTheFolderItIsIn() throws {
        try write(original, to: target)
        try makeLink(link, to: "../dotfiles/claude.json")

        try installStatusLine()

        try assertWrittenThrough(to: "../dotfiles/claude.json")
        XCTAssertEqual(try text(at: SettingsFile.backupURL(for: link)), original)
    }

    /// `~/.claude` itself is a link, and the relative link inside it leads from the folder it is
    /// really in, not from the path it was reached by.
    func testARelativeLinkInALinkedFolderLeadsFromTheRealFolder() throws {
        let realFolder = dotfiles.appendingPathComponent("claude", isDirectory: true)
        try fm.createDirectory(at: realFolder, withIntermediateDirectories: true)
        let linkedFolder = home.appendingPathComponent(".claude")
        try makeLink(linkedFolder, to: realFolder.path)
        link = linkedFolder.appendingPathComponent("settings.json")
        try write(original, to: target)
        try makeLink(link, to: "../claude.json")

        try installStatusLine()

        try assertWrittenThrough(to: "../claude.json")
        XCTAssertEqual(try names(in: home), [".claude"], "nothing is written beside the linked folder")
    }

    func testALinkToALinkIsFollowedToTheFile() throws {
        let middle = dotfiles.appendingPathComponent("middle.json")
        try write(original, to: target)
        try makeLink(middle, to: "claude.json")
        try makeLink(link, to: middle.path)

        try installStatusLine()

        try assertWrittenThrough(to: middle.path)
        XCTAssertEqual(try type(of: middle), .typeSymbolicLink)
        XCTAssertEqual(try type(of: SettingsFile.backupURL(for: link)), .typeRegular)
        XCTAssertEqual(try text(at: SettingsFile.backupURL(for: link)), original)
    }

    // MARK: - A link that leads nowhere

    func testAMissingTargetInAFolderThatIsThereIsCreated() throws {
        try makeLink(link, to: target.path)

        try installStatusLine()

        try assertWrittenThrough(to: target.path)
        XCTAssertEqual(try names(in: home), ["settings.json"], "there was nothing to copy")
    }

    func testATargetInAMissingFolderIsAnErrorThatChangesNothing() throws {
        let gone = root.appendingPathComponent("gone/claude.json")
        try makeLink(link, to: gone.path)

        XCTAssertThrowsError(try installStatusLine()) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileNoSuchFile, "\(error)")
        }

        XCTAssertEqual(try type(of: link), .typeSymbolicLink)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link.path), gone.path)
        XCTAssertEqual(try names(in: root), ["dotfiles", "home"])
        XCTAssertEqual(try names(in: home), ["settings.json"])
    }

    func testLinksThatLeadInACircleAreAnErrorThatChangesNothing() throws {
        let other = home.appendingPathComponent("other.json")
        try makeLink(link, to: "other.json")
        try makeLink(other, to: "settings.json")

        XCTAssertThrowsError(try installStatusLine()) { error in
            XCTAssertTrue(error is CocoaError, "\(error)")
        }

        XCTAssertEqual(try type(of: link), .typeSymbolicLink)
        XCTAssertEqual(try type(of: other), .typeSymbolicLink)
        XCTAssertEqual(try names(in: home), ["other.json", "settings.json"])
    }
}
