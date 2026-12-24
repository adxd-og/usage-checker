import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P3, item 12: a poll names the ids it asks for, and only
/// their fetches run. The fetches are closures here, so no test opens a socket, reads the
/// keychain or starts a CLI.
final class ProviderCoordinatorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_793_100_000)

    /// For the test that writes files.
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProviderCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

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

    /// From the server's bytes to the disk: figures that overflow as they are worked out used to
    /// keep both files from being written, for every provider in them.
    func testBothFilesAreWrittenWhenAServersDollarsOverflow() async throws {
        let usage = try ClaudeOAuthProvider.usage(fromPayload: Data("""
        {
          "five_hour": {"utilization": 42.0, "resets_at": null},
          "iguana_necktie": {"utilization": 1e10, "resets_at": null, "limit_dollars": 1e308},
          "extra_usage": {"is_enabled": true, "monthly_limit": 1, "used_credits": -1e308}
        }
        """.utf8))
        XCTAssertEqual(usage.buckets.last?.credit?.usedDollars, .infinity)
        let sent = try XCTUnwrap(usage.extraUsage)
        XCTAssertEqual(sent.utilization, -.infinity)

        let answer = Fixture.snapshot(id: "claude", buckets: usage.buckets, extraUsage: sent, at: now)
        var asked = fetches(Asked())
        asked.claude = { _ in answer }
        let poll = await ProviderCoordinator(fetches: asked).snapshot(
            polled: ["claude", "codex"], adminKey: nil, betaHeader: "", preferAdmin: false, now: now
        )

        let statusURL = directory.appendingPathComponent("status.json")
        let lastKnownURL = directory.appendingPathComponent("last-known.json")
        await StatusFileWriter(fileURL: statusURL, minimumInterval: 0).write(
            StatusFileWriter.build(aliases: .none, services: poll.services, costs: [:], agents: .none, now: now), now: now
        )
        await LastKnownStore(fileURL: lastKnownURL).remember(poll.services)

        XCTAssertTrue(FileManager.default.fileExists(atPath: statusURL.path), "status.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: lastKnownURL.path), "last-known.json")
        let status = try StatusFile.decoder.decode(StatusSnapshot.self, from: Data(contentsOf: statusURL))
        XCTAssertEqual(status.services.map(\.id), ["claude", "codex"])
        XCTAssertEqual(status.services.first?.windows.map(\.id), ["five_hour", "extra_usage"])
        XCTAssertEqual(status.services.first?.windows.map(\.percent), [42, 0])
        let stored = await LastKnownStore(fileURL: lastKnownURL).load(now: now)
        XCTAssertEqual(Set(stored.keys), ["claude", "codex"])
        XCTAssertEqual(stored["claude"]?.buckets.map(\.id), ["five_hour"])
        XCTAssertEqual(stored["claude"]?.extraUsage, ExtraUsage(
            isEnabled: true, monthlyLimit: sent.monthlyLimit, usedCredits: sent.usedCredits, utilization: 0
        ))
    }

    /// The stale notice's tooltip and Settings print `lastError`: the first message left after
    /// the check.
    func testThePollsErrorIsTheFirstMessageWithSomethingToShow() async {
        let at = now
        var asked = fetches(Asked())
        asked.codex = { Fixture.snapshot(id: "codex", state: .error, stateMessage: "\u{202E}\u{1B}", at: at) }
        asked.grok = { Fixture.snapshot(id: "grok", state: .error, stateMessage: "HTTP 502: \u{202E}bad\u{1B} gateway", at: at) }
        let poll = await ProviderCoordinator(fetches: asked).snapshot(
            polled: ["codex", "grok"], adminKey: nil, betaHeader: "", preferAdmin: false, now: now
        )
        XCTAssertEqual(poll.services.map(\.stateMessage), [nil, "HTTP 502: bad gateway"])
        XCTAssertEqual(poll.lastError, PollFailure(provider: "Grok", message: "HTTP 502: bad gateway"))
    }

    /// Spec 2026-12-23 UX pass § U2, O24: the reason under "Can't refresh" is a failing provider's.
    /// One that is closed, or has nothing to be read with, did not fail.
    func testTheReasonForAFailedPollIsTheFirstFailingProvidersNotAQuietOnes() {
        func said(_ id: String, _ state: ServiceState, _ message: String?) -> ServiceSnapshot {
            Fixture.snapshot(id: id, state: state, stateMessage: message, at: now)
        }
        let closed = said("antigravity", .notRunning, "Antigravity isn't running")
        let unread = said("antigravity", .unavailable, "Install agy to read the limits")
        let grok = said("grok", .error, "HTTP 502")
        let claude = said("claude", .notSignedIn, "Sign in to Claude Code")
        XCTAssertEqual(ProviderCoordinator.failure(in: [closed, grok]), PollFailure(provider: grok.displayName, message: "HTTP 502"))
        XCTAssertEqual(ProviderCoordinator.failure(in: [unread, grok]), PollFailure(provider: grok.displayName, message: "HTTP 502"))
        XCTAssertNil(ProviderCoordinator.failure(in: [closed, unread, said("codex", .ok, "Weekly limit only")]))
        XCTAssertEqual(
            ProviderCoordinator.failure(in: [claude, closed, grok]),
            PollFailure(provider: claude.displayName, message: "Sign in to Claude Code")
        )
        XCTAssertEqual(ProviderCoordinator.failure(in: [grok, claude])?.provider, grok.displayName)
        XCTAssertEqual(ProviderCoordinator.failure(in: [said("codex", .error, nil), grok])?.provider, grok.displayName,
                       "one that failed without a word leaves the reason to the next")
    }

    func testAPollNamesTheProviderThatFailedBesideOneThatIsClosed() async {
        let at = now
        var asked = fetches(Asked())
        asked.antigravity = {
            Fixture.snapshot(id: "antigravity", state: .notRunning, stateMessage: "Antigravity isn't running", at: at)
        }
        asked.grok = { Fixture.snapshot(id: "grok", state: .error, stateMessage: "HTTP 502", at: at) }
        let coordinator = ProviderCoordinator(fetches: asked)
        func failure(polled: Set<String>) async -> PollFailure? {
            await coordinator.snapshot(
                polled: polled, adminKey: nil, betaHeader: "", preferAdmin: false, now: now
            ).lastError
        }
        let beside = await failure(polled: ["antigravity", "grok"])
        XCTAssertEqual(beside, PollFailure(provider: "Grok", message: "HTTP 502"))
        let alone = await failure(polled: ["antigravity"])
        XCTAssertNil(alone)
    }
}
