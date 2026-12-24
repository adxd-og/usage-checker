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
}
