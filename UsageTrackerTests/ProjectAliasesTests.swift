import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8: which name a project goes by, asked by a log's key and by what
/// a live session knows of its chat.
final class ProjectAliasesTests: XCTestCase {
    private let tracker = "/Users/me/Desktop/Usage tracker"

    private func slug(_ providerID: String, _ path: String) -> String {
        providerID == "claude" ? ProjectWorktrees.claudeSlug(path) : ProjectWorktrees.codexSlug(path)
    }

    // MARK: By a log's key

    func testEveryProvidersKeyOfOneFolderGivesTheSameAlias() {
        let aliases = ProjectAliases([tracker: "Brioche"])
        for provider in ["claude", "codex", "grok", "mistral"] {
            XCTAssertEqual(aliases.name(providerID: provider, slug: slug(provider, tracker)), "Brioche", provider)
            XCTAssertEqual(aliases.folder(providerID: provider, slug: slug(provider, tracker)), tracker, provider)
        }
        XCTAssertEqual(aliases.name(path: tracker), "Brioche")
        XCTAssertEqual(aliases.name(path: tracker + "/"), "Brioche")
    }

    func testAFolderWithADashASpaceOrAnAccentIsFound() {
        for path in ["/srv/a-b", "/srv/a b", "/srv/a.b", "/srv/a b%41-é·x", "/srv/caf\u{E9}", "/srv/日本"] {
            let aliases = ProjectAliases([path: "Named"])
            // A log keeps the form its CLI was handed, composed or not.
            for form in [path, path.precomposedStringWithCanonicalMapping, path.decomposedStringWithCanonicalMapping] {
                XCTAssertEqual(aliases.name(providerID: "claude", slug: slug("claude", form)), "Named", form)
                XCTAssertEqual(aliases.name(providerID: "codex", slug: slug("codex", form)), "Named", form)
                XCTAssertEqual(aliases.name(path: form), "Named", form)
            }
        }
    }

    func testAProjectWithoutAnAliasKeepsItsName() {
        for aliases in [ProjectAliases.none, ProjectAliases(["/srv/shop": "Storefront"])] {
            XCTAssertEqual(aliases.name(providerID: "codex", slug: slug("codex", "/srv/blog")), "srv / blog")
            XCTAssertEqual(
                aliases.name(providerID: "claude", slug: "-srv-blog", decoded: { "\($0) \($1)" }), "claude -srv-blog"
            )
            XCTAssertEqual(aliases.name(path: "/srv/blog"), "srv / blog")
            XCTAssertNil(aliases.folder(providerID: "claude", slug: "-srv-blog"))
        }
    }

    /// A key that is no path: a rollout without a folder is filed under its own name.
    func testAKeyThatIsNoPathHasNoAlias() {
        let aliases = ProjectAliases(["/": "Root", "/srv/shop": "Storefront"])
        XCTAssertEqual(aliases.name(providerID: "codex", slug: "rollout-1"), "rollout-1")
        XCTAssertNil(aliases.folder(providerID: "mistral", slug: ""))
        XCTAssertNil(aliases.folder(providerID: "claude", slug: ""))
    }

    func testAFolderInsideARenamedOneIsAProjectOfItsOwn() {
        let aliases = ProjectAliases(["/srv/shop": "Storefront", "/srv": "Everything"])
        let inside = "/srv/shop/scripts"
        for provider in ["claude", "codex"] {
            XCTAssertNil(aliases.folder(providerID: provider, slug: slug(provider, inside)), provider)
        }
        XCTAssertEqual(aliases.name(path: inside), "shop / scripts")
        XCTAssertNil(aliases.project(source: .claude, logSlug: slug("claude", inside), startFolder: inside))
        XCTAssertNil(aliases.project(source: .codex, logSlug: nil, startFolder: inside))
        XCTAssertEqual(ProjectAliases(["/srv/shop": "Storefront", inside: "Tools"]).name(path: inside), "Tools")
    }

    // MARK: By a live session

    func testALiveClaudeChatGoesByItsLogsKeyWhereverTheAgentIsNow() {
        let aliases = ProjectAliases(["/srv/shop": "Storefront"])
        let shop = ProjectAlias(folder: "/srv/shop", name: "Storefront")
        for start in [nil, "/srv/shop", "/srv/shop/scripts", "/srv/blog"] {
            XCTAssertEqual(
                aliases.project(source: .claude, logSlug: "-srv-shop", startFolder: start), shop, start ?? "no folder"
            )
        }
        XCTAssertNil(aliases.project(source: .claude, logSlug: "-srv-blog", startFolder: "/srv/shop"))
    }

    func testUntilItsLogIsKnownALiveChatGoesByTheFolderItStartedIn() {
        let aliases = ProjectAliases(["/srv/shop": "Storefront"])
        for source in [AgentSource.claude, .codex] {
            XCTAssertEqual(
                aliases.project(source: source, logSlug: nil, startFolder: "/srv/shop/")?.name, "Storefront", source.rawValue
            )
            XCTAssertNil(aliases.project(source: source, logSlug: nil, startFolder: "/srv/blog"), source.rawValue)
            XCTAssertNil(aliases.project(source: source, logSlug: nil, startFolder: nil), source.rawValue)
        }
    }

    /// Claude Code cuts a key longer than 200 characters to its first 200, "-" and a hash: the live
    /// row still finds its folder.
    func testAVeryLongPathsCutKeyIsTheKeyOfTheFolderTheChatStartedIn() {
        let deep = "/srv/" + Array(repeating: "storefront", count: 25).joined(separator: "/")
        let whole = ProjectWorktrees.claudeSlug(deep)
        let cut = String(whole.prefix(200)) + "-1a2b3c"
        XCTAssertEqual(
            ProjectAliases([deep: "Deep"]).project(source: .claude, logSlug: cut, startFolder: deep)?.name, "Deep"
        )
        XCTAssertNil(ProjectAliases([deep: "Deep"]).project(source: .claude, logSlug: cut, startFolder: nil))
        // The whole key of the folder above is not a cut one.
        XCTAssertNil(
            ProjectAliases([deep + "/scripts": "Scripts"])
                .project(source: .claude, logSlug: whole, startFolder: deep + "/scripts")
        )
    }

    /// A key of 200 characters is whole: it names its own folder, whichever folder the row met
    /// first, here one beside it whose key opens with the same 199 characters.
    func testAKeyOfTwoHundredCharactersIsWholeAndNeverAnotherFoldersCutOne() {
        let own = "/" + String(repeating: "a", count: 198) + "b"
        let beside = "/" + String(repeating: "a", count: 198) + "c"
        let log = ProjectWorktrees.claudeSlug(own)
        XCTAssertEqual(log.count, 200)
        XCTAssertNil(ProjectAliases([beside: "Beside"]).project(source: .claude, logSlug: log, startFolder: beside))
        XCTAssertEqual(
            ProjectAliases([own: "Own"]).project(source: .claude, logSlug: log, startFolder: beside)?.name, "Own"
        )
    }

    // MARK: Two folders

    /// Claude Code keeps the chats of "a b" and "a-b" in one folder.
    func testAKeyTwoFoldersShareShowsAnAliasOnlyWhenTheyHaveTheSame() {
        let apart = ProjectAliases(["/srv/a b": "One", "/srv/a-b": "Two"])
        XCTAssertNil(apart.folder(providerID: "claude", slug: "-srv-a-b"))
        XCTAssertEqual(apart.name(providerID: "claude", slug: "-srv-a-b", decoded: { _, _ in "real" }), "real")
        XCTAssertNil(apart.project(source: .claude, logSlug: "-srv-a-b", startFolder: "/srv/a b"), "a live row says neither too")
        XCTAssertEqual(apart.name(providerID: "codex", slug: slug("codex", "/srv/a b")), "One")
        XCTAssertEqual(apart.project(source: .codex, logSlug: nil, startFolder: "/srv/a-b")?.name, "Two")

        let one = ProjectAliases(["/srv/a b": "One"])
        XCTAssertEqual(one.name(providerID: "claude", slug: "-srv-a-b"), "One")
        XCTAssertEqual(one.project(source: .claude, logSlug: "-srv-a-b", startFolder: "/srv/a-b")?.name, "One")

        let together = ProjectAliases(["/srv/a b": "One", "/srv/a-b": "One"])
        XCTAssertEqual(together.name(providerID: "claude", slug: "-srv-a-b"), "One")
        XCTAssertEqual(together.folder(providerID: "claude", slug: "-srv-a-b"), "/srv/a b")
    }

    func testTwoFoldersWithOneLastNameAreTwoProjects() {
        let aliases = ProjectAliases(["/srv/one/app": "First", "/srv/two/app": "Second"])
        XCTAssertEqual(aliases.name(providerID: "claude", slug: "-srv-one-app"), "First")
        XCTAssertEqual(aliases.name(providerID: "claude", slug: "-srv-two-app"), "Second")
        // An alias may say what another project is really called: the folder tells the two apart.
        let borrowed = ProjectAliases(["/srv/one/app": "two / app"])
        let mine = slug("codex", "/srv/one/app"), theirs = slug("codex", "/srv/two/app")
        XCTAssertEqual(borrowed.name(providerID: "codex", slug: mine), borrowed.name(providerID: "codex", slug: theirs))
        XCTAssertEqual(borrowed.folder(providerID: "codex", slug: mine), "/srv/one/app")
        XCTAssertNil(borrowed.folder(providerID: "codex", slug: theirs))
    }

    func testAWorktreeIsAProjectOfItsOwn() {
        let aliases = ProjectAliases(["/srv/shop": "Storefront"])
        XCTAssertNil(aliases.folder(providerID: "claude", slug: "-srv-shop-wt-fix"))
        XCTAssertNil(aliases.project(source: .codex, logSlug: nil, startFolder: "/srv/shop-wt-fix"))
        XCTAssertEqual(ProjectAliases(["/srv/shop-wt-fix": "The fix"]).name(path: "/srv/shop-wt-fix"), "The fix")
    }
}
