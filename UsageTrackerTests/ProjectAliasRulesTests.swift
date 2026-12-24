import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8: what may stand as the name of a project, and what may stand
/// as the folder it belongs to.
final class ProjectAliasRulesTests: XCTestCase {
    // MARK: The name

    func testAnAliasIsOneLineWithNothingATerminalWouldActOn() {
        XCTAssertEqual(ProjectAliasRules.cleaned("  Store \n\t front "), "Store front")
        XCTAssertEqual(
            ProjectAliasRules.cleaned(TerminalStringFixture.hostile("Shop")),
            TerminalStringFixture.cleanedHostile("Shop")
        )
    }

    func testAnAliasIsHeldToFortyCharacters() throws {
        let whole = String(repeating: "a", count: 40)
        XCTAssertEqual(ProjectAliasRules.cleaned(whole), whole)
        let cut = try XCTUnwrap(ProjectAliasRules.cleaned(String(repeating: "a", count: 4_000)))
        XCTAssertEqual(cut, String(repeating: "a", count: 39) + "…")
        XCTAssertEqual(ProjectAliasRules.cleaned(cut), cut, "a name read back from the file is the name saved")
        // One family is one character and seven scalars: the scalars are bounded too.
        let families = try XCTUnwrap(ProjectAliasRules.cleaned(String(repeating: "👨‍👩‍👧‍👦", count: 40)))
        XCTAssertLessThanOrEqual(families.unicodeScalars.count, 160)
        XCTAssertTrue(families.hasPrefix("👨‍👩‍👧‍👦") && families.hasSuffix("…"))
    }

    func testANameWithNothingToSeeIsNoAlias() {
        for blank in [nil, "", "  \n", "\u{200B}\u{2060}", "\u{200D}", "\u{3164}"] as [String?] {
            XCTAssertNil(ProjectAliasRules.cleaned(blank), blank.debugDescription)
        }
    }

    func testTheFoldersOwnNameOrNothingIsNoAlias() {
        XCTAssertEqual(ProjectName.display(path: "/srv/shop"), "srv / shop")
        XCTAssertNil(ProjectAliasRules.alias(typed: " srv / shop ", for: "/srv/shop"))
        XCTAssertNil(ProjectAliasRules.alias(typed: "", for: "/srv/shop"))
        XCTAssertEqual(ProjectAliasRules.alias(typed: " Storefront ", for: "/srv/shop"), "Storefront")
    }

    // MARK: The folder

    func testAFolderIsAnAbsolutePathWithoutItsLastSlash() {
        XCTAssertEqual(ProjectAliasRules.key("/srv/shop"), "/srv/shop")
        XCTAssertEqual(ProjectAliasRules.key("/srv/shop//"), "/srv/shop")
        XCTAssertEqual(ProjectAliasRules.key("/"), "/")
        for relative in ["", "shop", "~/shop", "../shop"] {
            XCTAssertNil(ProjectAliasRules.key(relative), relative)
        }
        XCTAssertNotNil(ProjectAliasRules.key("/" + String(repeating: "a", count: 1_023)))
        XCTAssertNil(ProjectAliasRules.key("/" + String(repeating: "a", count: 1_024)), "no folder on a Mac has it")
    }

    func testAnEncodedPathIsReadBackWhole() {
        for path in ["/Users/me/Desktop/Usage tracker", "/Users/me/a b%41-é·x", "/tmp/日本", "/srv/50%"] {
            XCTAssertEqual(ProjectAliasRules.path(encoded: ProjectWorktrees.codexSlug(path)), path)
        }
        // A rollout's own name, vibe without a folder, bytes that are no text, a relative path.
        for other in ["rollout-2026-12-23", "", "%2FUsers%FF", "Users%2Fme"] {
            XCTAssertNil(ProjectAliasRules.path(encoded: other), other)
        }
    }

    // MARK: The field

    /// The folder in the menu of a live row is the one the chat's name goes by, not where the agent is.
    func testALiveRowNamesTheFolderItsChatStartedIn() {
        var row = Fixture.agentSession(cwd: "/srv/shop")
        XCTAssertEqual(ProjectAliasRules.folder(of: row), "/srv/shop")
        // Met halfway, in a folder inside: the log's key says which folder above it is.
        row = Fixture.agentSession(cwd: "/srv/my shop/scripts/lib")
        row.logSlug = "-srv-my-shop"
        XCTAssertEqual(ProjectAliasRules.folder(of: row), "/srv/my shop")
        // A name it has is changed where it is kept.
        row.alias = ProjectAlias(folder: "/srv/my-shop", name: "Storefront")
        XCTAssertEqual(ProjectAliasRules.folder(of: row), "/srv/my-shop")
        let codex = Fixture.agentSession(source: .codex, cwd: "/srv/shop/scripts")
        XCTAssertEqual(ProjectAliasRules.folder(of: codex), "/srv/shop/scripts")
    }

    func testARowWithoutAKnownFolderOffersNoRename() {
        var row = Fixture.agentSession(cwd: nil)
        XCTAssertNil(ProjectAliasRules.folder(of: row))
        row.logSlug = "-srv-shop"
        XCTAssertNil(ProjectAliasRules.folder(of: row), "a key cannot be read back into a path")
        row = Fixture.agentSession(cwd: "/srv/blog")
        row.logSlug = "-srv-shop"
        XCTAssertNil(ProjectAliasRules.folder(of: row), "the name would go to a folder the row does not go by")
    }

    func testTheFieldEndsWithTheKeyboardButNotInTheMiddleOfASave() {
        XCTAssertTrue(ProjectAliasRules.fieldEnds(hasKeyboard: false, isSaving: false))
        XCTAssertFalse(ProjectAliasRules.fieldEnds(hasKeyboard: true, isSaving: false))
        XCTAssertFalse(ProjectAliasRules.fieldEnds(hasKeyboard: false, isSaving: true))
    }

    /// A CLI says where it is as the disk does, with links followed.
    func testAFolderPickedThroughALinkIsTheOneItLeadsTo() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProjectAliasRulesTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let shop = directory.appendingPathComponent("shop", isDirectory: true)
        try FileManager.default.createDirectory(at: shop, withIntermediateDirectories: true)
        let link = directory.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shop)
        let picked = try XCTUnwrap(ProjectAliasRules.folder(picked: link))
        XCTAssertTrue(picked.hasSuffix("/shop"), picked)
        XCTAssertEqual(picked, ProjectAliasRules.folder(picked: shop))
        XCTAssertEqual(
            ProjectAliasRules.folder(picked: URL(fileURLWithPath: "/srv/gone", isDirectory: true)), "/srv/gone",
            "a folder that went meanwhile keeps its path"
        )
    }
}
