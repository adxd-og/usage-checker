import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P3, item 12: a poll names the ids it asks for, and only
/// their fetches run. The fetches are closures here, so no test opens a socket, reads the
/// keychain or starts a CLI.
final class ProviderCoordinatorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_793_100_000)

    /// What was asked, in the order it was asked. An actor: the coordinator asks its
    /// providers at the same time.
    private actor Asked {
        private(set) var calls: [String] = []
        func note(_ call: String) { calls.append(call) }
    }

    /// Every fetch notes itself and answers with a service of its own id, holding `buckets`.
    private func fetches(
        _ asked: Asked,
        buckets: @escaping @Sendable (String) -> [UsageBucket] = { [Fixture.bucket(id: $0 + "_window", percent: 10)] }
    ) -> ProviderCoordinator.Fetches {
        let at = now
        @Sendable func answer(_ id: String, _ call: String) async -> ServiceSnapshot {
            await asked.note(call)
            return Fixture.snapshot(id: id, buckets: buckets(id), at: at)
        }
        return ProviderCoordinator.Fetches(
            claude: { await answer("claude", "claude \($0)") },
            admin: { await answer("anthropic-admin", "anthropic-admin \($0)") },
            codex: { await answer("codex", "codex") },
            antigravity: { await answer("antigravity", "antigravity") },
            grok: { await answer("grok", "grok") },
            mistral: { await answer("mistral", "mistral") }
        )
    }

    func testAskingForOneProviderCallsItsFetchAlone() async {
        for id in ProviderCoordinator.serviceIDs.sorted() {
            let asked = Asked()
            let poll = await ProviderCoordinator(fetches: fetches(asked)).snapshot(
                polled: [id], adminKey: "key", betaHeader: "beta", preferAdmin: false, now: now
            )
            let calls = await asked.calls
            XCTAssertEqual(calls.count, 1, "\(id): \(calls)")
            XCTAssertTrue(calls.first?.hasPrefix(id) == true, "\(id): \(calls)")
            XCTAssertEqual(poll.services.map(\.id), [id])
            XCTAssertEqual(poll.fetchedAt, now)
        }
    }

    func testAskingForNothingCallsNothing() async {
        let asked = Asked()
        let poll = await ProviderCoordinator(fetches: fetches(asked)).snapshot(
            polled: [], adminKey: "key", betaHeader: "", preferAdmin: true, now: now
        )
        let calls = await asked.calls
        XCTAssertEqual(calls, [])
        XCTAssertTrue(poll.services.isEmpty)
    }

    func testAskingForEveryProviderListsThemInTheUsualOrder() async {
        let asked = Asked()
        let poll = await ProviderCoordinator(fetches: fetches(asked)).snapshot(
            polled: ProviderCoordinator.serviceIDs, adminKey: "key", betaHeader: "", preferAdmin: false, now: now
        )
        let calls = await asked.calls
        XCTAssertEqual(calls.count, ProviderCoordinator.serviceIDs.count)
        XCTAssertEqual(
            poll.services.map(\.id), ["claude", "anthropic-admin", "codex", "antigravity", "grok", "mistral"]
        )
    }

    func testAnOrganisationWithNoKeyIsNotAsked() async {
        for key in [nil, ""] as [String?] {
            let asked = Asked()
            let poll = await ProviderCoordinator(fetches: fetches(asked)).snapshot(
                polled: ["anthropic-admin"], adminKey: key, betaHeader: "", preferAdmin: true, now: now
            )
            let calls = await asked.calls
            XCTAssertEqual(calls, [], "\(key ?? "nil")")
            XCTAssertTrue(poll.services.isEmpty)
        }
    }

    func testAHeldClaudeAnswerIsShownWithoutAsking() async {
        let asked = Asked()
        let held = Fixture.snapshot(
            id: "claude", buckets: [Fixture.bucket(id: "five_hour", percent: 42, kind: .session)],
            at: now.addingTimeInterval(-60)
        )
        let poll = await ProviderCoordinator(fetches: fetches(asked)).snapshot(
            polled: ["claude", "codex"], adminKey: nil, betaHeader: "", preferAdmin: false, claudeHeld: held, now: now
        )
        let calls = await asked.calls
        XCTAssertEqual(calls, ["codex"])
        XCTAssertEqual(poll.services.first, held)
    }

    func testClaudeIsAskedWithTheBetaHeaderAndTheOrganisationWithItsKey() async {
        let asked = Asked()
        _ = await ProviderCoordinator(fetches: fetches(asked)).snapshot(
            polled: ["claude", "anthropic-admin"], adminKey: "key-1", betaHeader: "oauth-2025", preferAdmin: false, now: now
        )
        let calls = await asked.calls
        XCTAssertEqual(calls.sorted(), ["anthropic-admin key-1", "claude oauth-2025"])
    }

    // MARK: - The intake (spec 2026-12-23 § P3)

    /// Whichever provider it came from, and a held answer too: what leaves the coordinator has
    /// been through `ServerReadingRules.checked`.
    func testEveryProvidersAnswerLeavesTheCoordinatorChecked() async {
        let broken: @Sendable (String) -> [UsageBucket] = { id in
            [
                Fixture.bucket(id: id + "_broken", percent: .infinity, kind: .session),
                Fixture.bucket(id: id + "_window", percent: 104, kind: .weekly, windowLength: 1e13),
            ]
        }
        let held = Fixture.snapshot(id: "claude", buckets: broken("claude"), at: now)
        for claudeHeld in [nil, held] as [ServiceSnapshot?] {
            let poll = await ProviderCoordinator(fetches: fetches(Asked(), buckets: broken)).snapshot(
                polled: ProviderCoordinator.serviceIDs, adminKey: "key", betaHeader: "", preferAdmin: false,
                claudeHeld: claudeHeld, now: now
            )
            XCTAssertEqual(Set(poll.services.map(\.id)), ProviderCoordinator.serviceIDs)
            for service in poll.services {
                XCTAssertEqual(service.buckets.map(\.id), [service.id + "_window"])
                XCTAssertEqual(service.buckets.map(\.utilization), [104], service.id)
                XCTAssertEqual(service.buckets.map(\.windowLength), [nil], service.id)
            }
        }
    }
}
