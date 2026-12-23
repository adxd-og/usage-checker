import XCTest
@testable import Omelette

/// Spec 2026-12-23 features 4.5 § F5: what a row, VoiceOver and the MCP server say about what ended
/// a turn.
final class TurnEndCopyTests: XCTestCase {
    private let locale = Locale(identifier: "en_GB")
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = locale
        return c
    }
    /// Sunday 2026-09-06 11:20 UTC.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 11, minute: 20))!
    }

    private func row(
        _ reason: TurnEndReason, error: String? = nil, agents: Int = 0, back: TimeInterval? = nil
    ) -> String {
        TurnEndCopy.row(
            reason, error: error, agents: agents, resetsAt: back.map { now.addingTimeInterval($0) },
            now: now, calendar: calendar, locale: locale
        )
    }

    private func mcp(_ reason: TurnEndReason, error: String? = nil, back: TimeInterval? = nil) -> String {
        TurnEndCopy.mcp(
            reason, error: error, resetsAt: back.map { now.addingTimeInterval($0) },
            now: now, calendar: calendar, locale: locale
        )
    }

    func testALimitSaysWhenItIsBackWhereThatIsKnown() {
        XCTAssertEqual(row(.limit, back: 160 * 60), "Usage limit · back 14:00")
        XCTAssertEqual(row(.limit, back: 4 * 86_400 + 175 * 60), "Usage limit · back Thu 14:15")
        XCTAssertEqual(row(.limit), "Rate limited")
    }

    func testALimitWhoseResetHasPassedIsBackSinceThen() {
        XCTAssertEqual(row(.limit, back: 60), "Usage limit · back 11:21")
        XCTAssertEqual(row(.limit, back: 0), "Usage limit · back since 11:20")
        XCTAssertEqual(row(.limit, back: -60), "Usage limit · back since 11:19")
        XCTAssertEqual(row(.limit, back: -86_400), "Usage limit · back since 5 Sep, 11:20", "a day ago needs its date")
        XCTAssertEqual(mcp(.limit, back: -60), "usage limit, back since 11:19")
    }

    func testEachDocumentedErrorHasItsPhraseAndAnUnknownOneIsAnError() {
        let phrases = [
            "authentication_failed": "Stopped: sign-in failed",
            "oauth_org_not_allowed": "Stopped: organization not allowed",
            "account_on_hold": "Stopped: account on hold",
            "billing_error": "Stopped: billing problem",
            "invalid_request": "Stopped: invalid request",
            "model_not_found": "Stopped: model not found",
            "server_error": "Stopped: server error",
            "max_output_tokens": "Stopped: output limit reached",
            "cloud_credential_error": "Stopped: cloud sign-in failed",
            "unknown": "Stopped: error",
            "a_word_of_a_later_version": "Stopped: error",
        ]
        for (error, words) in phrases {
            XCTAssertEqual(row(.error, error: error), words, error)
            XCTAssertEqual(TurnEndCopy.stopped(error: error), words, error)
        }
        XCTAssertEqual(row(.error), "Stopped: error")
    }

    func testTheOtherReasonsSayWhatHappened() {
        XCTAssertEqual(row(.limitBack), "Limit is back · press Enter")
        XCTAssertEqual(row(.interrupted), "Interrupted")
        XCTAssertEqual(row(.background, agents: 2), "Waiting for 2 background agents")
        XCTAssertEqual(row(.background, agents: 1), "Waiting for 1 background agent")
    }

    func testVoiceOverHearsNoDot() {
        let spoken = TurnEndCopy.spoken(
            .limit, error: nil, agents: 0, resetsAt: now.addingTimeInterval(160 * 60),
            now: now, calendar: calendar, locale: locale
        )
        XCTAssertEqual(spoken, "Usage limit, back 14:00")
        XCTAssertEqual(
            TurnEndCopy.spoken(
                .limit, error: nil, agents: 0, resetsAt: now, now: now, calendar: calendar, locale: locale
            ),
            "Usage limit, back since 11:20"
        )
    }

    func testTheMCPSentenceSaysTheSameInItsOwnShape() {
        XCTAssertEqual(mcp(.limit, back: 160 * 60), "usage limit, back 14:00")
        XCTAssertEqual(mcp(.limit), "rate limited")
        XCTAssertEqual(mcp(.limitBack), "limit is back, press Enter in its terminal")
        XCTAssertEqual(mcp(.error, error: "server_error"), "stopped (server error)")
        XCTAssertEqual(mcp(.error), "stopped (error)")
        XCTAssertEqual(mcp(.interrupted), "interrupted")
        XCTAssertEqual(mcp(.background), "waiting for background agents")
    }
}
