import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F8, on a chat's row in History.
final class SessionAliasCopyTests: XCTestCase {
    private let aliases = ProjectAliases(["/Users/tester/Projects/alpha": "Storefront"])

    func testTheTooltipOfARenamedProjectsChatNamesTheFolder() {
        let chat = SessionFixture.session(id: "s1", title: "Checkout")
        XCTAssertEqual(
            SessionCopy.rowHelp(chat, expanded: false, aliases: aliases, home: "/Users/tester"),
            "Show this chat's breakdown. Folder: ~/Projects/alpha"
        )
        XCTAssertEqual(
            SessionCopy.rowHelp(chat, expanded: true, aliases: .none, home: "/Users/tester"),
            "Hide this chat's breakdown"
        )
    }

    /// The name of a chat is its own; only one without a name is called after its project.
    func testAChatsOwnNameStandsWhateverItsProjectIsCalled() {
        let title = { (chat: SessionSummary) in
            SessionCopy.rowTitle(
                chat, aliases: self.aliases, calendar: SessionFixture.calendar, locale: SessionFixture.locale
            )
        }
        XCTAssertEqual(title(SessionFixture.session(id: "s1", title: "Checkout")), "Checkout")
        XCTAssertTrue(title(SessionFixture.session(id: "s2", title: nil)).hasPrefix("Storefront · "))
    }

    /// Spec 2026-12-23 UX pass § U6, S26: "a chat's full title is its row's help".
    func testTheTooltipOpensWithTheChatsWholeName() {
        let name = "Fix the release script so that the image holds the app alone and the feed follows the rebuilt file"
        XCTAssertEqual(
            SessionCopy.rowTooltip(
                SessionFixture.session(id: "s1", title: name), expanded: false, aliases: aliases, home: "/Users/tester",
                calendar: SessionFixture.calendar, locale: SessionFixture.locale
            ),
            "\(name)\nShow this chat's breakdown. Folder: ~/Projects/alpha"
        )
    }
}
