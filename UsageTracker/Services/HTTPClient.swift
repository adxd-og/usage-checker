import Foundation

enum HTTPClientError: LocalizedError, Sendable {
    case badStatus(Int, body: String)
    case rateLimited(retryAfter: TimeInterval?)
    case tooManyRetries
    case invalidResponse
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .badStatus(let code, _):
            // Never the response body: this string reaches the UI as `lastError`,
            // and a 401/403 body from the usage API can carry token detail. The
            // body is logged at the throw site instead, where only the console
            // sees it.
            if let reason = Self.reason(for: code) { return "HTTP \(code) (\(reason))" }
            return "HTTP \(code)"
        case .rateLimited(let retryAfter):
            // Clamped before it is formatted: `Int(_:)` traps on a wait that is not finite or is
            // past `Int.max` (spec 2026-11-20 small backlog 2 § E).
            if let s = retryAfter, !s.isNaN { return "Rate limited (retry after \(Int(HTTPClient.clampedWait(s)))s)" }
            return "Rate limited"
        case .tooManyRetries:
            return "Too many retries"
        case .invalidResponse:
            return "Invalid response"
        case .decoding(let msg):
            return "Decoding failed: \(msg)"
        }
    }

    /// A word for the codes a user can act on; anything else stays a bare number
    /// rather than inventing an explanation.
    private static func reason(for code: Int) -> String? {
        switch code {
        case 400: return "bad request"
        case 401: return "unauthorized"
        case 403: return "forbidden"
        case 404: return "not found"
        case 408: return "request timeout"
        case 500: return "server error"
        case 502: return "bad gateway"
        case 503: return "service unavailable"
        case 504: return "gateway timeout"
        default: return nil
        }
    }
}

struct HTTPClient: Sendable {
    let session: URLSession

    /// The default session has no URL cache: these requests carry Claude's OAuth token or an
    /// Admin API key, and a cached answer is stored with its request's headers (spec
    /// 2026-11-11 no URL cache § Credentialed session).
    init(session: URLSession = NetworkCachePolicy.uncachedSession) {
        self.session = session
    }

    func get<T: Decodable>(
        _ url: URL,
        headers: [String: String],
        as _: T.Type,
        maxRetries: Int = 3
    ) async throws -> T {
        let data = try await raw(url: url, method: "GET", body: nil, headers: headers, maxRetries: maxRetries)
        do {
            return try JSONDecoder.usageTracker.decode(T.self, from: data)
        } catch {
            throw HTTPClientError.decoding(String(describing: error))
        }
    }

    func getRaw(
        _ url: URL,
        headers: [String: String],
        maxRetries: Int = 3
    ) async throws -> Data {
        try await raw(url: url, method: "GET", body: nil, headers: headers, maxRetries: maxRetries)
    }

    func postJSON<T: Decodable>(
        _ url: URL,
        json: [String: Any],
        headers: [String: String],
        as _: T.Type,
        maxRetries: Int = 2
    ) async throws -> T {
        let body = try JSONSerialization.data(withJSONObject: json, options: [])
        var h = headers
        h["Content-Type"] = "application/json"
        let data = try await raw(url: url, method: "POST", body: body, headers: h, maxRetries: maxRetries)
        do {
            return try JSONDecoder.usageTracker.decode(T.self, from: data)
        } catch {
            throw HTTPClientError.decoding(String(describing: error))
        }
    }

    private func raw(
        url: URL,
        method: String,
        body: Data?,
        headers: [String: String],
        maxRetries: Int
    ) async throws -> Data {
        var attempt = 0
        var delay: UInt64 = 1_000_000_000
        while true {
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.httpBody = body
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            req.timeoutInterval = 15

            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw HTTPClientError.invalidResponse
            }

            let code = http.statusCode
            if (200..<300).contains(code) {
                return data
            }
            if code == 429 {
                // Retrying a rate-limit only deepens it. Surface Retry-After and let the
                // caller back off until it clears (the poll loop tries again later).
                throw HTTPClientError.rateLimited(retryAfter: Self.retryAfterSeconds(http))
            }
            if (500..<600).contains(code) && attempt < maxRetries {
                attempt += 1
                try? await Task.sleep(nanoseconds: delay)
                delay = min(delay * 2, 60_000_000_000)
                continue
            }
            let bodyStr = String(data: data, encoding: .utf8) ?? ""
            // The only place the body is allowed to surface — debugging a 4xx is
            // impossible without it, and the console is not the UI.
            NSLog("[UT] HTTP %d from %@: %@", code, url.absoluteString,
                  String(bodyStr.prefix(200)).trimmingCharacters(in: .whitespacesAndNewlines))
            throw HTTPClientError.badStatus(code, body: bodyStr)
        }
    }

    /// The spellings of an HTTP date a recipient has to accept (RFC 9110 § 5.6.7), the one in
    /// use first: IMF-fixdate, RFC 850 with its two-digit year, asctime with no zone (it is GMT).
    private static let retryAfterDateFormats = [
        "EEE, dd MMM yyyy HH:mm:ss 'GMT'",
        "EEEE, dd-MMM-yy HH:mm:ss 'GMT'",
        "EEE MMM d HH:mm:ss yyyy",
    ]

    /// Parses a `Retry-After` header (delta-seconds, or an HTTP date in one of its three
    /// spellings, `retryAfterDateFormats`) into seconds after `now`:
    /// the date form is measured against the clock the caller gives, the real one unless a
    /// test pins it (spec 2026-11-20 small backlog 2 § E). Clamped (`clampedWait`): a date
    /// already past or a negative number is no wait, and infinity or a date years ahead is a
    /// day. nil for an absent, empty or unreadable header, and for `nan`.
    /// Internal: Mistral's billing fetch reads its 429 the same way (`MistralBillingFetcher`).
    static func retryAfterSeconds(_ resp: HTTPURLResponse, now: Date = Date()) -> TimeInterval? {
        guard let raw = resp.value(forHTTPHeaderField: "Retry-After")?
            .trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if let secs = TimeInterval(raw) { return secs.isNaN ? nil : clampedWait(secs) }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "GMT")
        // A two-digit year that would be more than 50 years ahead is the past year with the
        // same digits (RFC 9110 § 5.6.7): it is read as the first such year from here on.
        // Exactly 50 years ahead is still the future, so the window opens one millisecond,
        // the formatter's own step, after the moment 50 years ago.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = fmt.timeZone
        fmt.twoDigitStartDate = calendar.date(byAdding: .year, value: -50, to: now)?.addingTimeInterval(0.001)
        for format in retryAfterDateFormats {
            fmt.dateFormat = format
            if let date = fmt.date(from: raw) { return clampedWait(date.timeIntervalSince(now)) }
        }
        return nil
    }

    /// The longest wait a `Retry-After` is read as: a day (spec 2026-11-20 small backlog 2 § E).
    /// Finite and far under what an `Int` holds, so nothing that formats or schedules it can
    /// trap; every caller holds a 429 for minutes at most, so a real header's wait reads as before.
    static let maximumRetryAfter: TimeInterval = 24 * 3600

    /// A wait as `retryAfterSeconds` answers it: never negative, never more than
    /// `maximumRetryAfter`.
    static func clampedWait(_ seconds: TimeInterval) -> TimeInterval {
        min(max(0, seconds), maximumRetryAfter)
    }
}

extension JSONDecoder {
    static let usageTracker: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) {
                if let date = parseFlexibleISODate(s) {
                    return date
                }
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "bad date: \(s)")
            }
            if let n = try? c.decode(Double.self) {
                return Date(timeIntervalSince1970: n > 10_000_000_000 ? n / 1000 : n)
            }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "unknown date type")
        }
        return d
    }()
}

private let fractionRegex = try! NSRegularExpression(pattern: #"\.(\d{1,9})"#)

func parseFlexibleISODate(_ raw: String) -> Date? {
    let s = normalizeFraction(raw)

    let withFraction = ISO8601DateFormatter()
    withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = withFraction.date(from: s) { return date }

    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    if let date = plain.date(from: stripFraction(s)) { return date }

    let withColon = ISO8601DateFormatter()
    withColon.formatOptions = [.withInternetDateTime, .withColonSeparatorInTimeZone]
    if let date = withColon.date(from: stripFraction(s)) { return date }

    return nil
}

private func normalizeFraction(_ s: String) -> String {
    let range = NSRange(s.startIndex..<s.endIndex, in: s)
    guard let match = fractionRegex.firstMatch(in: s, range: range),
          match.numberOfRanges >= 2,
          let digitsRange = Range(match.range(at: 1), in: s)
    else { return s }
    let digits = s[digitsRange]
    let trimmed = String(digits.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
    return s.replacingCharacters(in: digitsRange, with: trimmed)
}

private func stripFraction(_ s: String) -> String {
    let range = NSRange(s.startIndex..<s.endIndex, in: s)
    return fractionRegex.stringByReplacingMatches(in: s, range: range, withTemplate: "")
}

extension ISO8601DateFormatter {
    nonisolated(unsafe) static let usageTracker: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}
