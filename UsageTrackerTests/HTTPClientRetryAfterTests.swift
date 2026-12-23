import XCTest
@testable import Omelette

/// Spec 2026-11-20 small backlog 2 § E: `Retry-After` in its two forms, delta-seconds and an
/// HTTP-date, the date measured against the clock the caller gives. The date comes in the three
/// spellings RFC 9110 § 5.6.7 has a recipient accept (spec 2026-12-23 backlog closure § P4,
/// item 1). 2026-09-06 is a Sunday.
final class HTTPClientRetryAfterTests: XCTestCase {
    /// 2026-09-06 12:00:00 GMT.
    private let now = Date(timeIntervalSince1970: 1_788_696_000)

    private func response(retryAfter: String?) -> HTTPURLResponse {
        HTTPURLResponse(
            url: URL(string: "https://api.example.invalid/usage")!, statusCode: 429, httpVersion: "HTTP/1.1",
            headerFields: retryAfter.map { ["Retry-After": $0] } ?? [:]
        )!
    }

    func testASecondsValueIsTheWait() {
        XCTAssertEqual(HTTPClient.retryAfterSeconds(response(retryAfter: "120"), now: now), 120)
    }

    func testADateAheadIsTheSecondsUntilIt() {
        XCTAssertEqual(
            HTTPClient.retryAfterSeconds(response(retryAfter: "Sun, 06 Sep 2026 12:01:30 GMT"), now: now), 90
        )
    }

    func testADateBehindIsNoWait() {
        XCTAssertEqual(
            HTTPClient.retryAfterSeconds(response(retryAfter: "Sun, 06 Sep 2026 11:59:00 GMT"), now: now), 0
        )
    }

    func testAMalformedValueIsNoAnswer() {
        for value in ["soon", "2026-09-06T12:01:30Z"] {
            XCTAssertNil(HTTPClient.retryAfterSeconds(response(retryAfter: value), now: now), value)
        }
        XCTAssertNil(HTTPClient.retryAfterSeconds(response(retryAfter: nil), now: now), "no header")
    }

    func testANegativeNumberIsNoWait() {
        XCTAssertEqual(HTTPClient.retryAfterSeconds(response(retryAfter: "-5"), now: now), 0)
    }

    func testTheLongestWaitIsADay() {
        XCTAssertEqual(HTTPClient.maximumRetryAfter, 86_400)
    }

    /// `Double` reads "inf" and "1e19", and a date a year ahead is a wait too: each is clamped
    /// to a day, finite and far under what an `Int` holds. "-inf" is no wait; "nan" no number.
    /// 2027-09-06 is a Monday.
    func testAWaitNoClockCanHoldIsClampedToADay() {
        for value in ["inf", "infinity", "1e19", "Mon, 06 Sep 2027 12:00:00 GMT"] {
            XCTAssertEqual(HTTPClient.retryAfterSeconds(response(retryAfter: value), now: now), 86_400, value)
        }
        XCTAssertEqual(HTTPClient.retryAfterSeconds(response(retryAfter: "-inf"), now: now), 0)
        XCTAssertNil(HTTPClient.retryAfterSeconds(response(retryAfter: "nan"), now: now))
    }

    func testTheRFC850FormIsAWaitLikeTheOthers() {
        XCTAssertEqual(
            HTTPClient.retryAfterSeconds(response(retryAfter: "Sunday, 06-Sep-26 12:01:30 GMT"), now: now), 90
        )
        XCTAssertEqual(
            HTTPClient.retryAfterSeconds(response(retryAfter: "Sunday, 06-Sep-26 11:59:00 GMT"), now: now), 0
        )
    }

    /// asctime pads a one-digit day with a space, so the day stands after two; it names no
    /// zone, and an HTTP date is always GMT.
    func testTheAsctimeFormIsAWaitWithOneSpaceOrTwoBeforeTheDay() {
        for value in ["Sun Sep  6 12:01:30 2026", "Sun Sep 6 12:01:30 2026"] {
            XCTAssertEqual(HTTPClient.retryAfterSeconds(response(retryAfter: value), now: now), 90, value)
        }
        for value in ["Sun Sep  6 11:59:00 2026", "Sun Sep 6 11:59:00 2026"] {
            XCTAssertEqual(HTTPClient.retryAfterSeconds(response(retryAfter: value), now: now), 0, value)
        }
    }

    /// `77` is 1977 at a 2026 clock, not 51 years ahead; `76` is 2076, 49 years ahead. The
    /// fifty years count from the clock the caller gives: at 2000-01-01 the line falls between
    /// `49` and `51`.
    func testATwoDigitYearMoreThanFiftyYearsAheadIsThePast() {
        func wait(_ value: String, at clock: Date) -> TimeInterval? {
            HTTPClient.retryAfterSeconds(response(retryAfter: value), now: clock)
        }
        XCTAssertEqual(wait("Tuesday, 06-Sep-77 12:00:00 GMT", at: now), 0)
        XCTAssertEqual(wait("Wednesday, 01-Jan-76 00:00:00 GMT", at: now), 86_400)

        let turnOfTheCentury = Date(timeIntervalSince1970: 946_684_800)
        XCTAssertEqual(wait("Monday, 01-Jan-51 00:00:00 GMT", at: turnOfTheCentury), 0)
        XCTAssertEqual(wait("Friday, 01-Jan-49 00:00:00 GMT", at: turnOfTheCentury), 86_400)
    }

    /// The line itself, to the second: fifty years ahead is still the future (2076), a second
    /// more is the past (1976). RFC 9110 § 5.6.7 says "more than 50 years".
    func testATwoDigitYearExactlyFiftyYearsAheadIsStillTheFuture() {
        XCTAssertEqual(
            HTTPClient.retryAfterSeconds(response(retryAfter: "Sunday, 06-Sep-76 12:00:00 GMT"), now: now), 86_400
        )
        XCTAssertEqual(
            HTTPClient.retryAfterSeconds(response(retryAfter: "Monday, 06-Sep-76 12:00:01 GMT"), now: now), 0
        )
    }
}
