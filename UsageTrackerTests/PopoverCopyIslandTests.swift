import XCTest
@testable import Omelette

/// Notch-island spec 2026-10-29 § 3.3 and plan ruling R15: the words the island's content
/// moved out of the 3.x popover keep their text and go through `PopoverCopy` — the strip's
/// title, the loading row, the cannot-refresh notice and its tooltip.
final class PopoverCopyIslandTests: XCTestCase {
    /// Sunday 2026-10-04 12:00 UTC.
    private let october4 = Date(timeIntervalSince1970: 1_791_115_200)

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testTheStripSaysBriocheAndTheLoadingRowSaysLoading() {
        XCTAssertEqual(PopoverCopy.appName, "Brioche")
        XCTAssertEqual(PopoverCopy.loading, "Loading…")
    }

    func testTheCannotRefreshNoticeSaysWhenTheDataIsFrom() {
        XCTAssertEqual(
            PopoverCopy.staleNotice(fetchedAt: october4, now: october4, calendar: utc, locale: Locale(identifier: "en_GB")),
            "Can't refresh — showing data from 12:00"
        )
    }

    /// Spec 2026-12-23 UX pass § U2, O24: "from 12:00" on numbers from yesterday read as today's.
    func testTheNoticeNamesTheDayWhenTheDataIsNotTodays() {
        XCTAssertEqual(
            PopoverCopy.staleNotice(
                fetchedAt: october4, now: october4.addingTimeInterval(86_400), calendar: utc, locale: Locale(identifier: "en_GB")
            ),
            "Can't refresh — showing data from 4 Oct, 12:00"
        )
    }

    /// Spec 2026-12-23 UX pass § U2, O24: the reason stands under the notice, not only in a hover,
    /// beside a Retry that is there with or without one.
    func testTheReasonStandsUnderTheNoticeWhenThePollGaveOne() {
        func reason(_ message: String) -> String? {
            PopoverCopy.staleReason(lastError: PollFailure(provider: "Claude", message: message))
        }
        XCTAssertEqual(reason(" Rate limited by usage API\n"), "Claude: Rate limited by usage API")
        XCTAssertEqual(reason(String(repeating: "x", count: 400))?.count, RetainedCopy.maxMessageLength)
        XCTAssertNil(reason(" "))
        XCTAssertNil(PopoverCopy.staleReason(lastError: nil), "the link stands alone")
        XCTAssertEqual(PopoverCopy.retry, "Retry")
    }

    func testTheNoticesTooltipIsTheLastErrorOrAPlainFallback() {
        func help(_ message: String) -> String {
            PopoverCopy.staleNoticeHelp(lastError: PollFailure(provider: "Claude", message: message))
        }
        XCTAssertEqual(help("HTTP 503"), "Claude: HTTP 503")
        XCTAssertEqual(PopoverCopy.staleNoticeHelp(lastError: nil), "The last refresh attempt failed.")
        XCTAssertEqual(help(" "), "The last refresh attempt failed.", "a blank error is no reason")
    }

    /// Spec 2026-12-23 UX pass § U2, O24: the reason says whose it is, once.
    func testAFailedRefreshNamesItsProviderOnce() {
        func line(_ provider: String, _ message: String) -> String? {
            PollFailure(provider: provider, message: message).line
        }
        XCTAssertEqual(line("Claude", " Rate limited by usage API\n"), "Claude: Rate limited by usage API")
        XCTAssertEqual(line("Codex", "Codex reported no limits"), "Codex reported no limits")
        XCTAssertEqual(line("Antigravity", "Antigravity isn't running"), "Antigravity isn't running")
        XCTAssertNil(line("Grok", " \n"))
    }
}
