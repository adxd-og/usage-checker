import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8: "remove in a Settings list".
final class ProjectNamesSettingsTests: XCTestCase {
    func testEveryNameHasARowWithItsFolder() {
        let rows = ProjectAliasCopy.rows(
            ProjectAliases(["/Users/me/Desktop/shop": "Storefront", "/srv/a\u{202E}b": "Archive"]), home: "/Users/me"
        )
        XCTAssertEqual(rows, [
            ProjectNameRow(id: "/srv/a\u{202E}b", title: "Archive", caption: "/srv/a\\u{202E}b"),
            ProjectNameRow(id: "/Users/me/Desktop/shop", title: "Storefront", caption: "~/Desktop/shop"),
        ])
        XCTAssertEqual(ProjectAliasCopy.rows(.none), [])
    }

    func testTwoFoldersUnderOneNameAreTwoRowsToRemove() {
        let rows = ProjectAliasCopy.rows(ProjectAliases(["/srv/two": "Shop", "/srv/one": "Shop"]), home: "/Users/me")
        XCTAssertEqual(rows.map(\.title), ["Shop", "Shop"])
        XCTAssertEqual(rows.map(\.id), ["/srv/one", "/srv/two"])
    }

    /// The list alone would not say how a name gets into it.
    func testTheSectionSaysHowToRename() {
        for way in [ProjectAliasCopy.menuItem, ProjectAliasCopy.addButton] {
            XCTAssertTrue(ProjectAliasCopy.namesFooter.contains(way), ProjectAliasCopy.namesFooter)
        }
        XCTAssertEqual(ProjectAliasCopy.noNames, "Every project goes by its folder's name")
        XCTAssertEqual(ProjectAliasCopy.removeLabel("Storefront"), "Remove the name Storefront")
    }

    func testAFileThatCouldNotBeReadIsSaidUnderTheListWithItsPlace() throws {
        XCTAssertNil(ProjectAliasCopy.note(nil))
        let said: [(ProjectNamesProblem, String)] = [
            (.notWhole, ProjectAliasStore.damagedName), (.unreadable, "project-aliases.json"),
            (.notAFile, "is a link or a folder"),
        ]
        for (problem, words) in said {
            let note = try XCTUnwrap(ProjectAliasCopy.note(problem))
            XCTAssertTrue(note.text.contains(words), note.text)
            XCTAssertTrue(note.text.contains(ProjectAliasCopy.namesFolder), note.text)
            XCTAssertEqual(note.token, .warning)
        }
    }
}
