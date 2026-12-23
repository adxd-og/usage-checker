import UserNotifications
import XCTest
@testable import Omelette

/// Spec 2026-12-23 UX pass § U2, O12: the notification's words, which claim only what is known, and
/// the page a click opens.
final class ProviderProblemCopyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_034_700)

    private func signedOut(_ reason: SignedOutReason?, id: String = "claude") -> ServiceSnapshot {
        var service = Fixture.snapshot(id: id, state: .notSignedIn)
        service.signedOutReason = reason
        return service
    }

    private func title(_ services: [ServiceSnapshot]) -> String? {
        ProviderProblemCopy.banner(for: services, at: now)?.title
    }

    func testASignInThatExpiredSaysSo() {
        XCTAssertEqual(
            ProviderProblemCopy.banner(for: [signedOut(.expired)], at: now),
            .init(
                title: "Claude: sign-in expired", body: "Its limits are not being watched.",
                serviceID: "claude", identifier: "provider-problem:1798034700:claude"
            )
        )
        XCTAssertNil(ProviderProblemCopy.banner(for: [], at: now))
    }

    /// Claude and Mistral say why they are signed out. "Expired" would send the user the wrong way.
    func testAKnownReasonIsSaidAsItIs() {
        XCTAssertEqual(title([signedOut(.notFound)]), "Claude: signed out")
        XCTAssertEqual(title([signedOut(.denied)]), "Claude: sign-in can't be read")
        XCTAssertEqual(title([signedOut(.unreadable)]), "Claude: sign-in can't be read")
    }

    /// Codex and Grok answer every failure as signed out and give no reason: a server that is down
    /// must not read as a sign-in that expired.
    func testASignedOutProviderWithoutAReasonCannotBeRead() {
        XCTAssertEqual(title([signedOut(nil, id: "codex")]), "Codex can't be read")
    }

    func testAProviderThatFailsCannotBeRead() {
        XCTAssertEqual(title([Fixture.snapshot(id: "grok", state: .error)]), "Grok can't be read")
    }

    /// A lost network as the providers really answer it.
    func testALostNetworkIsOneSentenceWhateverEachProviderCallsIt() {
        let lost = [Fixture.snapshot(id: "claude", state: .error), signedOut(nil, id: "codex"), signedOut(nil, id: "grok")]
        let banner = ProviderProblemCopy.banner(for: lost, at: now)
        XCTAssertEqual(banner?.title, "Claude, Codex and Grok can't be read")
        XCTAssertEqual(banner?.body, "Their limits are not being watched.")
        XCTAssertEqual(banner?.serviceID, "claude")
        XCTAssertEqual(title([signedOut(.expired), signedOut(nil, id: "codex")]), "Claude and Codex can't be read")
    }

    /// The banner's body and its **Open** button go to the page; closing it goes nowhere.
    func testAClickOnTheBannerOpensTheProvidersPage() throws {
        let banner = try XCTUnwrap(ProviderProblemCopy.banner(for: [signedOut(nil, id: "codex")], at: now))
        func page(_ action: String, identifier: String) -> String? {
            UsageNotifier.providerPage(identifier: identifier, action: action)
        }
        XCTAssertEqual(page(UNNotificationDefaultActionIdentifier, identifier: banner.identifier), "codex")
        XCTAssertEqual(page("AGENT_OPEN", identifier: banner.identifier), "codex")
        XCTAssertNil(page(UNNotificationDismissActionIdentifier, identifier: banner.identifier))
        XCTAssertNil(page(UNNotificationDefaultActionIdentifier, identifier: "agent-needsyou-1"))
    }

    func testTheIdentifierNamesThePageAClickOpens() {
        let identifier = "provider-problem:1798034700:anthropic-admin"
        XCTAssertEqual(ProviderProblemCopy.serviceID(fromIdentifier: identifier), "anthropic-admin")
        XCTAssertNil(ProviderProblemCopy.serviceID(fromIdentifier: "agent-needsyou-1"))
        XCTAssertNil(ProviderProblemCopy.serviceID(fromIdentifier: "provider-problem:1798034700:"))
        XCTAssertNil(ProviderProblemCopy.serviceID(fromIdentifier: "provider-problem:claude"))
        XCTAssertNil(AgentNotificationRules.sessionID(fromIdentifier: identifier))
    }
}
