import Foundation

actor ProviderCoordinator {
    /// Every service id `snapshot(...)` can return, one per provider it polls. History
    /// outlives its provider: records from one this build no longer polls stay on disk,
    /// and the dashboard's picker asks this set before offering an id. A provider added
    /// to `snapshot(...)` is added here, and to Settings › Providers, in the same commit.
    static let serviceIDs: Set<String> = ["claude", "anthropic-admin", "codex", "antigravity", "grok", "mistral"]

    /// How each provider is asked. `.live` is the app's; a test passes closures of its own, so
    /// it can say which fetches a poll ran without a socket, a keychain or a CLI.
    struct Fetches: Sendable {
        /// Claude's usage endpoint, with the beta header from Settings.
        var claude: @Sendable (_ betaHeader: String) async -> ServiceSnapshot
        /// The organisation's cost report, with its Admin API key.
        var admin: @Sendable (_ adminKey: String) async -> ServiceSnapshot
        var codex: @Sendable () async -> ServiceSnapshot
        var antigravity: @Sendable () async -> ServiceSnapshot
        var grok: @Sendable () async -> ServiceSnapshot
        var mistral: @Sendable () async -> ServiceSnapshot

        static let live = Fetches(
            claude: { await ClaudeOAuthProvider(betaHeader: $0).fetch() },
            admin: { await AnthropicAdminProvider(adminKey: $0).fetch() },
            codex: { await CodexProvider.shared.fetch() },
            antigravity: { await AntigravityProvider.shared.fetch() },
            grok: { await GrokProvider.shared.fetch() },
            mistral: { await MistralProvider.shared.fetch() }
        )
    }

    private let fetches: Fetches

    init(fetches: Fetches = .live) {
        self.fetches = fetches
    }

    /// One poll of the providers whose ids are in `polled` (`AppState.enabledServiceIDs`). One
    /// that is not in it is not fetched at all: no keychain read, no call (spec 2026-10-25
    /// § Package 1). The Admin API organisation also needs a key to be asked with.
    func snapshot(
        polled: Set<String>,
        adminKey: String?,
        betaHeader: String,
        preferAdmin: Bool,
        claudeHeld: ServiceSnapshot? = nil,
        now: Date = Date()
    ) async -> UsageSnapshot {
        let fetches = self.fetches

        // A poll the cadence holds back shows Claude's last answer instead of asking (spec
        // 2026-11-02 § Cadence).
        async let claudeSnap: ServiceSnapshot? = Self.claudeSnapshot(
            enabled: polled.contains("claude"), held: claudeHeld
        ) {
            await fetches.claude(betaHeader)
        }
        async let codexSnap: ServiceSnapshot? = {
            guard polled.contains("codex") else { return nil }
            return await fetches.codex()
        }()
        async let antigravitySnap: ServiceSnapshot? = {
            guard polled.contains("antigravity") else { return nil }
            return await fetches.antigravity()
        }()
        async let grokSnap: ServiceSnapshot? = {
            guard polled.contains("grok") else { return nil }
            return await fetches.grok()
        }()
        async let mistralSnap: ServiceSnapshot? = {
            guard polled.contains(MistralProvider.serviceID) else { return nil }
            return await fetches.mistral()
        }()
        async let adminSnap: ServiceSnapshot? = {
            guard polled.contains("anthropic-admin"), let adminKey, !adminKey.isEmpty else { return nil }
            return await fetches.admin(adminKey)
        }()

        let claude = await claudeSnap
        let codex = await codexSnap
        let antigravity = await antigravitySnap
        let grok = await grokSnap
        let mistral = await mistralSnap
        let admin = await adminSnap

        // Every provider's answer passes the one check here, a held one again.
        let services = Self.ordered(
            claude: claude, admin: admin, codex: codex, antigravity: antigravity, grok: grok, mistral: mistral,
            preferAdmin: preferAdmin
        ).map { ServerReadingRules.checked($0, now: now) }

        return UsageSnapshot(
            services: services,
            fetchedAt: now,
            isStale: false,
            lastError: Self.failure(in: services)
        )
    }

    /// The first failing provider with something to say, and what it said: the reason under "Can't
    /// refresh" (spec 2026-12-23 UX pass § U2, O24). Failing is what `ProviderWatch` counts; one that is
    /// closed, or has nothing to be read with, is quiet and gives no reason.
    nonisolated static func failure(in services: [ServiceSnapshot]) -> PollFailure? {
        for service in services {
            switch service.state {
            case .error, .notSignedIn:
                guard let message = service.stateMessage else { continue }
                return PollFailure(provider: service.displayName, message: message)
            case .ok, .notRunning, .unavailable:
                continue
            }
        }
        return nil
    }

    /// The poll's services in the order every surface lists them. Claude first and the
    /// Admin API organisation beside it — ahead of Claude when the user prefers the admin
    /// numbers and the admin call worked — then Codex, Antigravity, Grok and Mistral. A
    /// provider that is off is nil and simply absent: with Claude off the admin organisation
    /// leads on its own, whichever way `preferAdmin` points (spec 2026-10-25 § Package 1).
    /// `mistral` is defaulted so the callers that order the earlier providers compile unchanged.
    static func ordered(
        claude: ServiceSnapshot?,
        admin: ServiceSnapshot?,
        codex: ServiceSnapshot?,
        antigravity: ServiceSnapshot?,
        grok: ServiceSnapshot?,
        mistral: ServiceSnapshot? = nil,
        preferAdmin: Bool
    ) -> [ServiceSnapshot] {
        var services: [ServiceSnapshot] = []
        if preferAdmin, let admin, admin.state == .ok {
            services.append(admin)
            if let claude { services.append(claude) }
        } else {
            if let claude { services.append(claude) }
            if let admin { services.append(admin) }
        }
        if let codex { services.append(codex) }
        if let antigravity { services.append(antigravity) }
        if let grok { services.append(grok) }
        if let mistral { services.append(mistral) }
        return services
    }

    /// Claude's answer for one poll: none while Claude is off, the held answer when the
    /// cadence held this poll's fetch back (`ClaudePollCadenceRules.heldAnswer`), a fetch
    /// otherwise.
    static func claudeSnapshot(
        enabled: Bool,
        held: ServiceSnapshot?,
        fetch: () async -> ServiceSnapshot
    ) async -> ServiceSnapshot? {
        guard enabled else { return nil }
        if let held { return held }
        return await fetch()
    }
}
