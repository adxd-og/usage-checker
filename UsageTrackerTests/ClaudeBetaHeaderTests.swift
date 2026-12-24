import XCTest
@testable import Omelette

/// The usage endpoint answering 200 with one session window, keeping the `anthropic-beta` header
/// of the last request it got.
private final class BetaHeaderEndpointStub: URLProtocol {
    private static let payload = #"{"five_hour":{"utilization":7.0,"resets_at":"2026-10-04T12:49:59+00:00"}}"#
    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: String?

    static var lastBetaHeader: String? {
        get { lock.withLock { kept } }
        set { lock.withLock { kept = newValue } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastBetaHeader = request.value(forHTTPHeaderField: "anthropic-beta")
        let response = HTTPURLResponse(
            url: request.url ?? ClaudeOAuthProvider.usageURL, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Release 4.5 fix list § G2, P8's M3: the `anthropic-beta` header goes out beside the person's
/// token, so what is stored for it is sent only when it is one line of plain ASCII.
final class ClaudeBetaHeaderTests: XCTestCase {
    private let standard = SettingsStore.Defaults.anthropicBetaHeader
    private let now = Date(timeIntervalSince1970: 1_793_100_000)

    func testOneLineOfPlainASCIIIsSentAsItStands() {
        for stored in [
            standard, "oauth-2025-04-20, another-2026-01-01", " !~ ", String(repeating: "a", count: 256),
        ] {
            XCTAssertEqual(ClaudeOAuthProvider.sentBetaHeader(stored: stored), stored)
        }
    }

    func testAnythingElseIsNotSentAndTheDefaultIs() {
        for stored in [
            String(repeating: "a", count: 257), "oauth\nX-Other: 1", "oauth\rX-Other: 1", "oauth\r\nX-Other: 1",
            "oauth\n", "oauth\t2025", "oauth\u{0}", "oauth\u{7F}", "oauth-\u{E9}", "oauth-e\u{301}", "oauth\u{202E}2025",
        ] {
            XCTAssertEqual(ClaudeOAuthProvider.sentBetaHeader(stored: stored), standard, stored.debugDescription)
        }
    }

    /// An emptied field in Settings has always sent the header with nothing in it.
    func testAnEmptyValueStaysEmpty() {
        XCTAssertEqual(ClaudeOAuthProvider.sentBetaHeader(stored: ""), "")
    }

    /// The rule stands where every request passes: the provider itself.
    func testTheProvidersRequestCarriesTheHeaderTheRuleGives() async throws {
        for (stored, sent) in [
            ("oauth-1999-01-01, other", "oauth-1999-01-01, other"), ("oauth\u{202E}2025", standard), ("", ""),
        ] {
            BetaHeaderEndpointStub.lastBetaHeader = nil
            let snapshot = try await fetch(stored: stored)
            XCTAssertEqual(snapshot.state, .ok, stored.debugDescription)
            XCTAssertEqual(BetaHeaderEndpointStub.lastBetaHeader, sent, stored.debugDescription)
        }
    }

    private func fetch(stored: String) async throws -> ServiceSnapshot {
        let expiresAt = (now.timeIntervalSince1970 + 8 * 3600) * 1000
        let json = """
        {"claudeAiOauth":{"accessToken":"live","refreshToken":"r","expiresAt":\(expiresAt),
         "scopes":["user:inference"],"subscriptionType":"max","rateLimitTier":"default_claude_max_20x"}}
        """
        let oauth = try JSONDecoder().decode(ClaudeCredentials.self, from: Data(json.utf8)).claudeAiOauth
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BetaHeaderEndpointStub.self]
        let noAccount = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeBetaHeaderTests-\(UUID().uuidString).json")
        let at = now
        return await ClaudeOAuthProvider(
            http: HTTPClient(session: URLSession(configuration: configuration)),
            betaHeader: stored,
            cache: ClaudeCredentialsCache(),
            sources: ClaudeCredentialSources(
                file: { nil }, item: { .found(oauth) }, itemViaSecurityTool: { .found(oauth) }, keychainUnlocked: { true }
            ),
            renewal: ClaudeRenewal(gate: ClaudeRenewalGate(), locateBinary: { nil }, start: { _ in }),
            accountReader: ClaudeCodeAccountReader(fileURL: noAccount),
            now: { at }
        ).fetch()
    }
}
