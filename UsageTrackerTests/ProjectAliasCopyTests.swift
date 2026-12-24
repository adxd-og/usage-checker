import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8: "The real folder stays in the tooltip", and the words of the
/// field a project is named in.
@MainActor
final class ProjectAliasCopyTests: XCTestCase {
    private let home = "/Users/me"

    private func row(alias: String?) -> AgentSession {
        var row = Fixture.agentSession(
            host: AgentHostInfo(pid: 4242, bundleID: "com.googlecode.iterm2", tty: "/dev/ttys004")
        )
        row.name = "auth refactor"
        row.alias = alias.map { ProjectAlias(folder: "/Users/me/Desktop/Usage tracker", name: $0) }
        return row
    }

    // MARK: Tooltips

    func testARenamedRowsTooltipNamesTheFolderLast() {
        XCTAssertEqual(
            AgentRowText.jumpHelp(for: row(alias: "Storefront"), missedTab: false, home: home),
            "Jump to Storefront · auth refactor. Folder: ~/Desktop/Usage tracker"
        )
        XCTAssertEqual(
            AgentRowText.jumpHelp(for: row(alias: "Storefront"), missedTab: true, home: home),
            "Jump to Storefront · auth refactor. Last time cmux came to the front but did not select the tab."
                + " Folder: ~/Desktop/Usage tracker"
        )
    }

    func testARowUnderItsFoldersNameSaysNoMoreThanBefore() {
        XCTAssertEqual(
            AgentRowText.jumpHelp(for: row(alias: nil), missedTab: false, home: home),
            "Jump to Usage tracker · auth refactor"
        )
    }

    /// VoiceOver reads no tooltip.
    func testVoiceOverHearsTheFolderAsTheRowsHint() {
        XCTAssertEqual(
            AgentRowText.jumpHint(for: row(alias: "Storefront"), missedTab: false, home: home),
            "Brings the window running this agent to the front. Folder: ~/Desktop/Usage tracker"
        )
        XCTAssertEqual(
            AgentRowText.jumpHint(for: row(alias: nil), missedTab: false, home: home),
            "Brings the window running this agent to the front"
        )
    }

    func testAFoldersHiddenCharactersAreWrittenOut() {
        XCTAssertEqual(ProjectAliasCopy.folder("/Users/me/a\u{202E}b", home: home), "Folder: ~/a\\u{202E}b")
        XCTAssertEqual(ProjectAliasCopy.folder("/Users/me", home: home), "Folder: ~")
        XCTAssertEqual(ProjectAliasCopy.folder("/srv/shop", home: home), "Folder: /srv/shop")
    }

    func testWithoutAFolderThereIsNoHint() {
        XCTAssertEqual(ProjectAliasCopy.hint(folder: nil, home: home), "")
        XCTAssertEqual(ProjectAliasCopy.hint(folder: "/Users/me/shop", home: home), "Folder: ~/shop")
    }

    func testWithoutAFolderTheTooltipIsItsOwnWords() {
        XCTAssertEqual(ProjectAliasCopy.help("Storefront", folder: nil, home: home), "Storefront")
        XCTAssertEqual(ProjectAliasCopy.help("Storefront", folder: "/srv/shop", home: home), "Storefront. Folder: /srv/shop")
    }

    // MARK: The field

    /// Empty, the field shows the name the folder has without yours.
    func testTheEmptyFieldShowsTheFoldersNameOnOneLegibleLine() {
        XCTAssertEqual(ProjectAliasCopy.fieldPrompt("/srv/al\u{202E}pha"), #"srv / al\u{202E}pha"#)
        XCTAssertEqual(ProjectAliasCopy.fieldPrompt("/srv/al\npha"), "srv / al pha")
        XCTAssertEqual(ProjectAliasCopy.fieldPrompt("/al\u{200D}pha"), #"al\u{200D}pha"#)
        for name in ["Usage tracker", "résumé-site", "проект"] {
            XCTAssertEqual(ProjectAliasCopy.fieldPrompt("/\(name)"), name)
        }
    }

    func testTheFieldSaysWhichFolderAndHowToTakeTheNameBack() {
        XCTAssertEqual(ProjectAliasCopy.menuItem, "Rename project…")
        XCTAssertEqual(
            ProjectAliasCopy.fieldNote("/Users/me/Desktop/Usage tracker", home: home),
            "Folder: ~/Desktop/Usage tracker. Up to 40 characters; leave it empty to use the folder's own name."
        )
    }

    func testANameThatWasNotTakenSaysWhy() {
        XCTAssertEqual(
            ProjectAliasCopy.failure(.tooMany),
            "Brioche keeps 200 project names. Remove one in Settings › General › Project names."
        )
        XCTAssertEqual(ProjectAliasCopy.failure(.notSaved), "The name couldn't be saved.")
        XCTAssertEqual(
            ProjectAliasCopy.failure(.unreadable),
            "Nothing was saved: Brioche can't open project-aliases.json in ~/Library/Application Support/UsageTracker."
        )
        XCTAssertEqual(
            ProjectAliasCopy.failure(.notAFile),
            "Nothing was saved: project-aliases.json in ~/Library/Application Support/UsageTracker is a link or a folder, not a file of its own."
        )
        XCTAssertEqual(
            SettingsCopy.tildePath(
                ProjectAliasStore.defaultFileURL.deletingLastPathComponent().path, home: NSHomeDirectory()
            ),
            ProjectAliasCopy.namesFolder
        )
    }
}
