import Foundation

private struct OAuthUsageResponse: Decodable, Sendable {
    /// Every rate-limit window in the payload, keyed by its JSON field name. Decoded
    /// dynamically so a window added server-side (a new model family, a new product
    /// surface) shows up in the app without a code change.
    let windows: [String: WindowDTO]
    let extraUsage: ExtraDTO?
    let limits: [LimitDTO]

    struct WindowDTO: Decodable, Sendable {
        let utilization: Double?
        let resetsAt: Date?
        let usedPercentage: Double?
        /// A funded dollar pool's limit and spend, in WHOLE dollars: the live
        /// `iguana_necktie` carries `"limit_dollars": 250, "used_dollars": 230.92068` and
        /// claude.ai shows it as "$19 of $250 left". Unlike `extra_usage`, which is in
        /// cents. nil on every rate-limit window.
        let limitDollars: Double?
        let usedDollars: Double?

        enum CodingKeys: String, CodingKey {
            case utilization
            case resetsAt = "resets_at"
            case usedPercentage = "used_percentage"
            case limitDollars = "limit_dollars"
            case usedDollars = "used_dollars"
        }

        var normalizedPercent: Double? {
            // The usage API reports these as a PERCENT already (0–100): a value of 1.0
            // means 1%, not 100%. This used to multiply values <= 1.0 by 100 (assuming a
            // 0–1 fraction), which turned a genuine 1% into 100% on low-usage windows
            // like "Sonnet only". Bounds are clamped downstream via clampedPercent.
            utilization ?? usedPercentage
        }

        /// The credit pool behind a funded dollar window; nil for a rate-limit window.
        /// A pool that reports no `used_dollars` is read off its percentage, so a funded
        /// pool is always a credit pool — never a window competing for the headline.
        var credit: CreditPool? {
            guard let limit = limitDollars, limit > 0 else { return nil }
            let used = usedDollars ?? limit * (normalizedPercent ?? 0) / 100
            return CreditPool(usedDollars: used, limitDollars: limit)
        }
    }

    struct ExtraDTO: Decodable, Sendable {
        let isEnabled: Bool?
        let monthlyLimit: Double?
        let usedCredits: Double?
        let utilization: Double?

        enum CodingKeys: String, CodingKey {
            case isEnabled = "is_enabled"
            case monthlyLimit = "monthly_limit"
            case usedCredits = "used_credits"
            case utilization
        }
    }

    /// One entry of the modern `limits` array (server-side since ~July 2026).
    /// Scoped windows (e.g. Fable's weekly cap) exist ONLY here — their legacy
    /// per-key fields arrive as null. `severity`/`is_active`/`surface` are
    /// deliberately not decoded: the UI derives urgency from the percent.
    struct LimitDTO: Decodable, Sendable {
        let kind: String?
        let group: String?
        let percent: Double?
        let resetsAt: Date?
        let scope: ScopeDTO?

        enum CodingKeys: String, CodingKey {
            case kind, group, percent, scope
            case resetsAt = "resets_at"
        }

        struct ScopeDTO: Decodable, Sendable {
            let model: ModelDTO?

            struct ModelDTO: Decodable, Sendable {
                let id: String?
                let displayName: String?

                enum CodingKeys: String, CodingKey {
                    case id
                    case displayName = "display_name"
                }
            }
        }

        /// Display-ready scope name when the limit is model-scoped: "Fable".
        var scopeName: String? {
            let name = scope?.model?.displayName ?? scope?.model?.id
            return name?.isEmpty == false ? name : nil
        }
    }

    /// A dollar-denominated pool, not a rate-limit window.
    ///
    /// The live payload carries `nimbus_quill` at the top level next to the real
    /// windows: `{"utilization": 0.0, "resets_at": null, "limit_dollars": null,
    /// "used_dollars": null, "remaining_dollars": null}`. It reports `utilization`
    /// exactly the way a window does, so the generic decoder below happily published it
    /// as a "Nimbus Quill 0%" bar in the popover, the widget and the history log — on
    /// accounts where the pool isn't even switched on.
    ///
    /// The dollar keys are the tell, and they identify the object even when every one of
    /// their values is null, so presence is checked on the container rather than on the
    /// decoded values.
    struct DollarPoolDTO: Decodable, Sendable {
        let isDollarPool: Bool
        let utilization: Double?
        let resetsAt: Date?
        let limitDollars: Double?
        let usedDollars: Double?

        private enum CodingKeys: String, CodingKey {
            case utilization
            case resetsAt = "resets_at"
            case limitDollars = "limit_dollars"
            case usedDollars = "used_dollars"
            case remainingDollars = "remaining_dollars"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            isDollarPool = c.contains(.limitDollars)
                || c.contains(.usedDollars)
                || c.contains(.remainingDollars)
            utilization = try? c.decodeIfPresent(Double.self, forKey: .utilization)
            resetsAt = try? c.decodeIfPresent(Date.self, forKey: .resetsAt)
            limitDollars = try? c.decodeIfPresent(Double.self, forKey: .limitDollars)
            usedDollars = try? c.decodeIfPresent(Double.self, forKey: .usedDollars)
        }

        /// The pool is worth a row only when there is real money behind it: a null or
        /// zero `limit_dollars` is a pool the account doesn't have. A funded pool keeps
        /// its dollars, so the bucket built from it is a credit pool (`WindowDTO.credit`).
        /// It needs one of its two figures: a null `utilization` is read off the dollars
        /// (used over limit; `clampedPercent` bounds it downstream), a null `used_dollars`
        /// off the percent (`WindowDTO.credit`). A pool that reports neither says nothing.
        var asWindow: WindowDTO? {
            guard let limit = limitDollars, limit > 0,
                  let percent = utilization ?? usedDollars.map({ $0 * 100 / limit })
            else { return nil }
            return WindowDTO(
                utilization: percent, resetsAt: resetsAt, usedPercentage: nil,
                limitDollars: limit, usedDollars: usedDollars
            )
        }
    }

    /// Swallows per-element decode failures so one unexpected entry in
    /// `limits` can't hide the rest of the array.
    private struct Lossy<T: Decodable & Sendable>: Decodable, Sendable {
        let value: T?
        init(from decoder: Decoder) {
            self.value = try? T(from: decoder)
        }
    }

    private struct AnyKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        var windows: [String: WindowDTO] = [:]
        for key in c.allKeys where key.stringValue != "extra_usage" {
            // `extra_usage` also carries a `utilization` field, hence the by-name skip
            // above; anything else that decodes as a window object and reports a percent
            // is treated as one.
            if let pool = try? c.decode(DollarPoolDTO.self, forKey: key), pool.isDollarPool {
                // A dollar pool is either a credit pool with money behind it or nothing
                // at all — never a 0% bar. `spend` (the usage-credits object) has no
                // dollar keys of this shape and no `utilization`, so it falls through and
                // is skipped below.
                if let window = pool.asWindow { windows[key.stringValue] = window }
                continue
            }
            guard let dto = try? c.decode(WindowDTO.self, forKey: key),
                  dto.normalizedPercent != nil else { continue }
            windows[key.stringValue] = dto
        }
        self.windows = windows
        self.limits = (AnyKey(stringValue: "limits").flatMap {
            try? c.decodeIfPresent([Lossy<LimitDTO>].self, forKey: $0)
        } ?? []).compactMap(\.value)
        self.extraUsage = AnyKey(stringValue: "extra_usage").flatMap {
            try? c.decodeIfPresent(ExtraDTO.self, forKey: $0)
        }
    }
}

/// What one poll uses for Claude: credentials (and whether they came from Claude Code, so
/// the copy in memory takes them), or why there are none.
enum ClaudeCredentialResolution: Equatable, Sendable {
    case use(ClaudeCredentials.OAuth, fromSource: Bool)
    case signedOut(SignedOutReason, message: String)
}

final class ClaudeOAuthProvider: UsageProvider, Sendable {
    static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    /// The usage endpoint is undocumented and identifies callers by Claude Code's own
    /// User-Agent. Keep this roughly in step with the shipping CLI — a version far in
    /// the past is the first thing a server-side filter would reject.
    static let userAgent = "claude-code/2.1.247"

    /// The id of every snapshot this provider builds. The popover maps a provider tab
    /// to its agent rows with `AgentSource(rawValue: service.id)`, so this string has
    /// to stay equal to `AgentSource.claude.rawValue` (AgentSourceServiceIDTests).
    static let serviceID = "claude"

    var serviceID: String { ClaudeOAuthProvider.serviceID }

    /// Default for the settings switch (spec 2026-10-25 § Design › Package 1): on wherever
    /// this Mac shows Claude — Claude Code's `~/.claude`, the Claude app in /Applications
    /// or ~/Applications, or a Claude reading Omelette kept, which covers Claude Code run
    /// under `CLAUDE_CONFIG_DIR` with no `~/.claude`. Every existing user has one of them,
    /// so the switch starts on for them and nothing changes.
    static var isClaudeInstalled: Bool {
        isClaudeInstalled(
            home: NSHomeDirectory(),
            fileExists: { FileManager.default.fileExists(atPath: $0) },
            lastKnownServiceIDs: { LastKnownStore.storedServiceIDs(fileURL: LastKnownStore.defaultFileURL) }
        )
    }

    /// The rule under `isClaudeInstalled`, with the machine passed in. The stored file is
    /// asked last: it is the one check that opens a file.
    static func isClaudeInstalled(
        home: String,
        fileExists: (String) -> Bool,
        lastKnownServiceIDs: () -> Set<String>
    ) -> Bool {
        fileExists(home + "/.claude")
            || fileExists("/Applications/Claude.app")
            || fileExists(home + "/Applications/Claude.app")
            || lastKnownServiceIDs().contains(Self.serviceID)
    }

    private let http: HTTPClient
    private let betaHeader: String
    /// What Omelette last read from Claude Code, for this run only (ruling 1a).
    private let cache: ClaudeCredentialsCache
    /// Claude Code's credentials file and keychain item, read without a dialog.
    private let sources: ClaudeCredentialSources
    /// How Claude Code is asked to renew an expired sign-in.
    private let renewal: ClaudeRenewal
    /// Claude Code's signed-in account in `~/.claude.json`, for the plan's name.
    private let accountReader: ClaudeCodeAccountReader
    private let now: @Sendable () -> Date

    init(
        http: HTTPClient = HTTPClient(),
        betaHeader: String = "oauth-2025-04-20",
        cache: ClaudeCredentialsCache = .shared,
        sources: ClaudeCredentialSources = .live,
        renewal: ClaudeRenewal = .live,
        accountReader: ClaudeCodeAccountReader = .shared,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.http = http
        self.betaHeader = Self.sentBetaHeader(stored: betaHeader)
        self.cache = cache
        self.sources = sources
        self.renewal = renewal
        self.accountReader = accountReader
        self.now = now
    }

    /// The `anthropic-beta` header a request carries beside the person's token, from the value kept
    /// in Settings: 256 characters of visible ASCII and spaces at the most go out as they stand, an
    /// empty value as an empty header. Anything else (a line break, a long text) is not sent, and
    /// the default header is.
    nonisolated static func sentBetaHeader(stored: String) -> String {
        guard stored.utf8.count <= 256, stored.utf8.allSatisfy({ (0x20...0x7E).contains($0) }) else {
            return SettingsStore.Defaults.anthropicBetaHeader
        }
        return stored
    }

    func fetch() async -> ServiceSnapshot {
        let now = self.now()
        var oauth: ClaudeCredentials.OAuth
        switch Self.resolve(cached: cache.load(), now: now, file: sources.file, item: sources.item) {
        case .use(let found, let fromSource):
            if fromSource { cache.save(found) }
            oauth = found
        case .signedOut(let reason, let message):
            return .notSignedIn(reason: reason, message: message, at: now)
        }

        let resp: OAuthUsageResponse
        do {
            resp = try await fetchUsage(token: oauth.accessToken)
        } catch HTTPClientError.badStatus(401, _) {
            // The token is dead, and refreshing it is Claude Code's job, never Omelette's.
            guard let renewed = await renewedAfterUnauthorized(dead: oauth, now: now) else {
                return .notSignedIn(reason: .expired, message: ClaudeSignInCopy.expiredMessage, at: now)
            }
            cache.save(renewed)
            oauth = renewed
            do {
                resp = try await fetchUsage(token: renewed.accessToken)
            } catch HTTPClientError.badStatus(401, _) {
                // Claude Code wrote a newer token and the server refuses it too: still signed
                // out, and the Sign in button is the way back.
                return .notSignedIn(reason: .expired, message: ClaudeSignInCopy.expiredMessage, at: now)
            } catch HTTPClientError.rateLimited(let retryAfter) {
                // The same answer as the first call's: the poll loop backs off by it.
                return .errorState(message: "Rate limited by usage API", at: now, retryAfter: retryAfter ?? 60)
            } catch {
                return .errorState(message: error.localizedDescription, at: now)
            }
        } catch HTTPClientError.rateLimited(let retryAfter) {
            return .errorState(message: "Rate limited by usage API", at: now, retryAfter: retryAfter ?? 60)
        } catch {
            return .errorState(message: error.localizedDescription, at: now)
        }

        // Claude read fine: a sign-in launched from the button is over.
        await renewal.gate.tokenArrived()

        let plan = ClaudePlanName.plan(
            configAccount: await accountReader.account(),
            subscriptionType: oauth.subscriptionType,
            rateLimitTier: oauth.rateLimitTier
        )

        let buckets = Self.buckets(from: resp)
        let extra = Self.extraUsage(from: resp)

        return ServiceSnapshot(
            id: serviceID,
            displayName: "Claude",
            icon: "sparkles",
            plan: plan,
            accountLabel: nil,
            buckets: buckets,
            extraUsage: extra,
            weekCost: nil,
            state: .ok,
            stateMessage: nil,
            fetchedAt: now
        )
    }

    // MARK: - Credentials

    /// Which credentials this poll uses, or why there are none (spec 2026-10-25 § Design ›
    /// Package 2, Sign in). Never puts a keychain dialog on screen.
    ///
    /// Claude Code owns the refresh lifecycle — it *rotates* its refresh token, so refreshing
    /// on our own would invalidate the CLI's copy and steal the session. We only ever read,
    /// cheapest source first: the copy in memory → the credentials file (no keychain at all)
    /// → Claude Code's item, read silently. A read or decode failure is no longer swallowed:
    /// with nothing usable anywhere, the item's own answer says why Claude is signed out.
    static func resolve(
        cached: ClaudeCredentials.OAuth?,
        now: Date,
        file: () -> ClaudeCredentials.OAuth?,
        item: () -> ClaudeSourceRead
    ) -> ClaudeCredentialResolution {
        if let cached, !isExpired(cached, at: now) { return .use(cached, fromSource: false) }

        // Copy missing or stale: ask Claude Code what it has now.
        let fromFile = file()
        let read = item()
        var winner: ClaudeCredentials.OAuth?
        var bestExpiry = cached?.expiresAt ?? 0
        if let fromFile, fromFile.expiresAt > bestExpiry {
            winner = fromFile
            bestExpiry = fromFile.expiresAt
        }
        if case .found(let fromItem) = read, fromItem.expiresAt > bestExpiry {
            winner = fromItem
        }
        if let winner { return .use(winner, fromSource: true) }
        // Nothing newer anywhere. An expired copy still beats no token: the usage API is the
        // authority on whether it is really dead, and a 401 there is recoverable.
        if let cached { return .use(cached, fromSource: false) }
        if let fromFile { return .use(fromFile, fromSource: true) }

        switch read {
        case .found(let fromItem): return .use(fromItem, fromSource: true)
        case .absent: return .signedOut(.notFound, message: ClaudeSignInCopy.notFoundMessage)
        case .refused: return .signedOut(.denied, message: ClaudeSignInCopy.deniedMessage)
        case .unreadable(let words): return .signedOut(.unreadable, message: words)
        }
    }

    /// The newest credentials Claude Code exposes, with no floor: after a 401 the token that
    /// just failed may still be the newest thing there. The file wins a tie.
    static func newest(file: ClaudeCredentials.OAuth?, item: ClaudeSourceRead) -> ClaudeCredentials.OAuth? {
        var candidates: [ClaudeCredentials.OAuth] = []
        if let file { candidates.append(file) }
        if case .found(let fromItem) = item { candidates.append(fromItem) }
        return candidates.max { $0.expiresAt < $1.expiresAt }
    }

    /// After a 401 (spec 2026-10-25 § Package 2, Renewal through Claude Code): a newer token
    /// Claude Code already wrote, or one it writes when Omelette starts it. Omelette never
    /// refreshes a token itself. A start needs, in this order: an expired token (`isExpired`,
    /// five minutes early; a 401 on one
    /// its own clock still gives time, revoked or signed out elsewhere, is not something a start
    /// fixes: it stays signed out, and Sign in is the way back), the gate's leave (one every five
    /// minutes, none during a sign-in from the button), the guard (ruling 2b: the login keychain
    /// unlocked, and the `security` read Claude Code itself makes went through silently just
    /// now, so Claude Code's read cannot raise a dialog either), and a `claude` to start. It
    /// counts only when the item's expiry moved past the dead token's.
    private func renewedAfterUnauthorized(dead: ClaudeCredentials.OAuth, now: Date) async -> ClaudeCredentials.OAuth? {
        if let newer = Self.newest(file: sources.file(), item: sources.item()),
           Self.isUsableRenewal(newer, after: dead) {
            return newer
        }
        guard Self.isExpired(dead, at: now) else { return nil }
        guard await renewal.gate.admission(now: now) == .run else { return nil }
        guard sources.keychainUnlocked(), case .found = sources.itemViaSecurityTool() else { return nil }
        guard let binary = renewal.locateBinary() else { return nil }
        let reads = sources
        let start = renewal.start
        let outcome = await renewal.gate.attempt(now: now) {
            await start(binary)
            guard case .found(let after) = reads.itemViaSecurityTool(), after.expiresAt > dead.expiresAt else {
                return nil
            }
            return after
        }
        guard case .renewed(let after) = outcome else { return nil }
        return after
    }

    /// Whether credentials found after a 401 are worth swapping in.
    ///
    /// The 401 path re-reads Claude Code's sources with no "beat this" floor, because
    /// the token that just failed may still be the newest thing on disk. That leaves it
    /// open to going *backwards*: a stale `~/.claude/.credentials.json` holding an older
    /// token than the one in the cache would win on the "different token" test alone and
    /// overwrite the cache with something even deader.
    ///
    /// `>=` rather than `>` on the expiry so a rotation landing in the same millisecond
    /// still counts — the access token is what has to differ.
    static func isUsableRenewal(
        _ candidate: ClaudeCredentials.OAuth,
        after expired: ClaudeCredentials.OAuth
    ) -> Bool {
        candidate.expiresAt >= expired.expiresAt && candidate.accessToken != expired.accessToken
    }

    /// Treats the token as expired a few minutes early, so a poll doesn't spend its
    /// request on a token that dies mid-flight.
    private static func isExpired(_ oauth: ClaudeCredentials.OAuth, at now: Date) -> Bool {
        now.timeIntervalSince1970 * 1000 > oauth.expiresAt - 5 * 60 * 1000
    }

    /// User-initiated keychain read (the Settings button): the only path in the app
    /// allowed to show the macOS permission dialog. Kept in memory on success — the next
    /// poll picks the credentials up.
    static func forceKeychainRead() throws {
        let oauth = try ClaudeKeychainReader.read().claudeAiOauth
        ClaudeCredentialsCache.shared.save(oauth)
    }

    // MARK: - Payload → model

    /// The one door into the payload-shaping logic that doesn't need a network
    /// round-trip: `OAuthUsageResponse` and the builders below stay private, and
    /// the tests exercise exactly the path `fetch()` takes.
    static func usage(fromPayload data: Data) throws -> (buckets: [UsageBucket], extraUsage: ExtraUsage?) {
        let resp = try JSONDecoder.usageTracker.decode(OAuthUsageResponse.self, from: data)
        return (buckets(from: resp), extraUsage(from: resp))
    }

    /// The modern `limits` array is the source of truth when present (scoped
    /// windows exist only there); legacy top-level windows it doesn't cover
    /// (promotional pools) are appended after. An empty/missing array means
    /// the exact pre-`limits` behavior.
    private static func buckets(from resp: OAuthUsageResponse) -> [UsageBucket] {
        let limitBuckets = buckets(fromLimits: resp.limits)
        guard !limitBuckets.isEmpty else { return buckets(from: resp.windows) }
        let taken = Set(limitBuckets.map(\.id))
        return limitBuckets + buckets(from: resp.windows).filter { !taken.contains($0.id) }
    }

    private static func extraUsage(from resp: OAuthUsageResponse) -> ExtraUsage? {
        guard let e = resp.extraUsage else { return nil }
        // The API reports these in CENTS: an Enterprise account showing
        // "$156.40 of $200.00" in Claude's own UI arrives here as
        // used_credits=15640, monthly_limit=20000.
        let monthlyLimit = (e.monthlyLimit ?? 0) / 100
        let usedCredits = (e.usedCredits ?? 0) / 100
        // Normalize to 0–100 to match UsageBucket.utilization. Prefer the unambiguous
        // used/limit ratio so the bar always agrees with the "$X / $Y" text beside it;
        // fall back to the raw utilization field (a 0–1 fraction from the API).
        let util: Double = {
            if monthlyLimit > 0 { return min(100, usedCredits / monthlyLimit * 100) }
            let u = e.utilization ?? 0
            return u <= 1.0 ? u * 100 : u
        }()
        return ExtraUsage(
            isEnabled: e.isEnabled ?? false,
            monthlyLimit: monthlyLimit,
            usedCredits: usedCredits,
            utilization: util
        )
    }

    /// Display metadata for the windows we know about; also fixes their order in the UI.
    /// `iguana_necktie` is claude.ai's "Cloud session credits": a prepaid dollar pool,
    /// not a window, which `buckets(from:)` marks as a credit pool by its dollars.
    private static let knownWindows: [(id: String, label: String, kind: BucketKind)] = [
        ("five_hour", "Current session", .session),
        ("seven_day", "All models", .weekly),
        ("seven_day_opus", "Opus only", .modelSpecific),
        ("seven_day_sonnet", "Sonnet only", .modelSpecific),
        ("seven_day_fable", "Fable only", .modelSpecific),
        ("seven_day_omelette", "Claude Design", .modelSpecific),
        ("seven_day_cowork", "Cowork", .modelSpecific),
        ("seven_day_oauth_apps", "OAuth apps", .modelSpecific),
        ("iguana_necktie", cloudSessionCreditsLabel, .other),
    ]

    /// The label and kind this build gives a window it knows by id — what `buckets(from:)`
    /// calls it. A status-line window OAuth did not report takes them
    /// (`StatusLineMergeRules`), so it reads as the window it is.
    static func knownWindow(id: String) -> (label: String, kind: BucketKind)? {
        knownWindows.first { $0.id == id }.map { (label: $0.label, kind: $0.kind) }
    }

    /// claude.ai's name for its prepaid cloud-session pool. `knownWindows` labels the
    /// pool's key with it, and `creditPoolIDs` finds the key by it.
    private static let cloudSessionCreditsLabel = "Cloud session credits"

    /// The keys this build knows as prepaid credit pools, read off `knownWindows` so the
    /// codename is written once. History keeps percents by id and nothing else, so a pool
    /// that has expired and left the payload can only be told apart by its key:
    /// `QuotaAnalytics.bucketInfos` gives it no entry rather than chart it under the
    /// codename.
    static let creditPoolIDs: Set<String> = Set(
        knownWindows.filter { $0.label == cloudSessionCreditsLabel }.map { $0.id }
    )

    /// What a funded dollar pool under a key this build doesn't know is called. A
    /// codename never reaches the UI: "Iguana Necktie" did, and "Nimbus Quill" before it.
    private static let includedCreditsLabel = "Included credits"

    private static func buckets(from windows: [String: OAuthUsageResponse.WindowDTO]) -> [UsageBucket] {
        var remaining = windows
        var buckets: [UsageBucket] = []

        for known in knownWindows {
            guard let dto = remaining.removeValue(forKey: known.id),
                  let p = dto.normalizedPercent else { continue }
            let credit = dto.credit
            buckets.append(UsageBucket(
                id: known.id,
                label: known.label,
                utilization: p,
                resetsAt: dto.resetsAt ?? .distantFuture,
                kind: credit == nil ? known.kind : .other,
                credit: credit
            ))
        }

        // Windows this build doesn't know by name (a new model's weekly cap, a new
        // surface) still get shown, with a label derived from the key. A funded dollar
        // pool is money, not a window: it is "Included credits" and `.other` whatever
        // its key looks like, so it never takes a weekly row or shows a codename.
        for (key, dto) in remaining.sorted(by: { $0.key < $1.key }) {
            guard let p = dto.normalizedPercent else { continue }
            let credit = dto.credit
            buckets.append(UsageBucket(
                id: key,
                label: credit == nil ? autoLabel(for: key) : includedCreditsLabel,
                utilization: p,
                resetsAt: dto.resetsAt ?? .distantFuture,
                kind: credit == nil ? autoKind(for: key) : .other,
                credit: credit
            ))
        }
        return buckets
    }

    /// Buckets from the modern `limits` array. Ids reuse the keys the app has
    /// published since v1.1.0 so history records, the widget, and threshold
    /// notifications stay continuous.
    private static func buckets(fromLimits limits: [OAuthUsageResponse.LimitDTO]) -> [UsageBucket] {
        var seen = Set<String>()
        var buckets: [UsageBucket] = []
        for limit in limits {
            guard let percent = limit.percent else { continue }
            let identity = identity(for: limit)
            // A duplicated server entry must not produce duplicate Identifiable
            // ids in SwiftUI lists — first occurrence wins.
            guard seen.insert(identity.id).inserted else { continue }
            buckets.append(UsageBucket(
                id: identity.id,
                label: identity.label,
                utilization: percent,
                resetsAt: limit.resetsAt ?? .distantFuture,
                kind: identity.kind
            ))
        }
        return buckets
    }

    private static func identity(
        for limit: OAuthUsageResponse.LimitDTO
    ) -> (id: String, label: String, kind: BucketKind) {
        let scopeName = limit.scopeName.flatMap(Self.displayScopeName)
        // From the name as it was sent, seen or not: history, the widget and the alerts are
        // keyed by the id.
        let scopeSlug = limit.scopeName.map(Self.slug)
        switch limit.kind {
        case "session":
            return ("five_hour", "Current session", .session)
        case "weekly_all":
            return ("seven_day", "All models", .weekly)
        case "weekly_scoped":
            return (
                scopeSlug.map { "seven_day_\($0)" } ?? "seven_day_scoped",
                scopeName.map { $0 + Self.onlySuffix } ?? Self.namelessScopeLabel,
                .modelSpecific
            )
        default:
            // A future kind still renders: id from kind (+ scope slug), label
            // from the scope name or the kind's words.
            let kindName = limit.kind ?? "limit"
            let id = scopeSlug.map { "\(kindName)_\($0)" } ?? kindName
            let label = scopeName.map { $0 + Self.onlySuffix }
                ?? kindName.split(separator: "_").map { String($0).capitalized }.joined(separator: " ")
            let bucketKind: BucketKind = {
                switch limit.group {
                case "session": return .session
                case "weekly": return scopeSlug == nil ? .weekly : .modelSpecific
                default: return autoKind(for: kindName)
                }
            }()
            return (id, label, bucketKind)
        }
    }

    /// "Fable" → "fable", "Claude Design" → "claude_design".
    private static func slug(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: " ", with: "_")
    }

    /// What a model-scoped window's label ends in: "Fable only".
    private static let onlySuffix = " only"

    /// A model-scoped window whose model has no name to show.
    private static let namelessScopeLabel = "Model-specific"

    /// The scope's name as a label may show it (`TerminalString.name`), short enough that
    /// `onlySuffix` still fits a label's 64 characters; nil when nothing of it can be seen,
    /// since "<nothing> only" would read "only". Keeps Anthropic's internal codenames out of
    /// the UI, mirroring autoLabel: a scope named "omelette" is Claude Design.
    private static func displayScopeName(_ name: String) -> String? {
        guard let shown = TerminalString.name(
            name,
            maxCharacters: TerminalString.maximumNameLength - onlySuffix.count,
            maxScalars: TerminalString.maximumNameScalars - onlySuffix.unicodeScalars.count
        ) else { return nil }
        return shown.lowercased() == "omelette" ? "Claude Design" : shown
    }

    /// "seven_day_fable" → "Fable only", "seven_day_code_review" → "Code Review".
    private static func autoLabel(for key: String) -> String {
        var stem = key
        let weeklyPrefix = "seven_day_"
        let isWeeklySub = stem.hasPrefix(weeklyPrefix)
        if isWeeklySub { stem.removeFirst(weeklyPrefix.count) }
        let words = stem.split(separator: "_").map { word -> String in
            // Anthropic's internal codenames shouldn't leak into the UI:
            // "omelette" is Claude Design (e.g. "seven_day_omelette_promotional").
            word == "omelette" ? "Claude Design" : String(word).capitalized
        }
        if isWeeklySub && words.count == 1 {
            return displayScopeName(words[0]).map { $0 + onlySuffix } ?? namelessScopeLabel
        }
        return words.joined(separator: " ")
    }

    private static func autoKind(for key: String) -> BucketKind {
        if key.hasPrefix("seven_day_") { return .modelSpecific }
        if key.contains("day") || key.contains("week") { return .weekly }
        if key.contains("hour") || key.contains("session") { return .session }
        return .other
    }

    private func fetchUsage(token: String) async throws -> OAuthUsageResponse {
        let headers = [
            "Authorization": "Bearer \(token)",
            "anthropic-beta": betaHeader,
            "anthropic-version": "2023-06-01",
            "User-Agent": Self.userAgent,
            "Accept": "application/json",
        ]
        return try await http.get(
            Self.usageURL,
            headers: headers,
            as: OAuthUsageResponse.self,
            maxRetries: 3
        )
    }
}

extension ServiceSnapshot {
    static func notSignedIn(reason: SignedOutReason? = nil, message: String, at date: Date) -> ServiceSnapshot {
        ServiceSnapshot(
            id: ClaudeOAuthProvider.serviceID,
            displayName: "Claude",
            icon: "sparkles",
            plan: nil,
            accountLabel: nil,
            buckets: [],
            extraUsage: nil,
            weekCost: nil,
            state: .notSignedIn,
            stateMessage: message,
            fetchedAt: date,
            signedOutReason: reason
        )
    }

    static func errorState(message: String, at date: Date, retryAfter: TimeInterval? = nil) -> ServiceSnapshot {
        ServiceSnapshot(
            id: ClaudeOAuthProvider.serviceID,
            displayName: "Claude",
            icon: "sparkles",
            plan: nil,
            accountLabel: nil,
            buckets: [],
            extraUsage: nil,
            weekCost: nil,
            state: .error,
            stateMessage: message,
            fetchedAt: date,
            retryAfter: retryAfter
        )
    }
}
