import Foundation

enum BucketKind: String, Sendable, Codable {
    case session
    case weekly
    case modelSpecific
    case other
}

/// A prepaid dollar pool's figures, in whole dollars (claude.ai shows the same pool
/// as "$19 of $250 left"). Money the account has, not a limit: when it runs dry the
/// plan's own windows take over.
struct CreditPool: Equatable, Sendable, Codable {
    let usedDollars: Double
    let limitDollars: Double
}

struct UsageBucket: Equatable, Sendable, Identifiable, Codable {
    let id: String
    let label: String
    let utilization: Double
    let resetsAt: Date
    let kind: BucketKind
    /// Total length of the window when the provider states it (CodexBarCore's
    /// `RateWindow.windowMinutes`). Optional with a nil default so records
    /// persisted by older builds still decode, and so the inference below
    /// remains the fallback for providers that report no length.
    var windowLength: TimeInterval? = nil
    /// Set when this bucket is a prepaid credit pool rather than a rate limit
    /// (claude.ai's "Cloud session credits"); `utilization` is then the share of the
    /// pool spent. Optional with a nil default for the same reason as `windowLength`:
    /// a `last-known.json` written by 3.0.1 has no such key and still decodes.
    var credit: CreditPool? = nil
    /// Where the numbers came from (spec 2026-11-02 Claude limits from the status line,
    /// § Source tag): `.statusLine` on Claude's session and weekly windows when Claude
    /// Code's status line fed them (`StatusLineMergeRules`), nil — the provider's own
    /// fetch, `.oauth` in effect — everywhere else. Optional with a nil default for the
    /// reason `windowLength` is: a `last-known.json` written before it has no such key
    /// and still decodes, and a nil one writes no key at all. A value this build does not
    /// know decodes as nil (the extension below).
    var source: ReadingSource? = nil
    /// When these numbers were new, where the source says so: the `asOf` of the
    /// status-line reading that fed the window. nil on the provider's own windows, which
    /// the service's `fetchedAt` dates. Every surface that says "from Claude Code" dates
    /// the window by it, never by `fetchedAt` or `retainedAt`.
    var asOf: Date? = nil
    /// The dollar allowance this window is counted in, as the provider counts it (spec
    /// 2026-11-10 Mistral provider § Windows: Vibe, "$17.88 of $300"). The same two figures
    /// as `credit`, but the window stays a limit: `isCreditPool` reads `credit` alone, so it
    /// still drives the headline, the alerts, the widget and the history. Optional with a nil
    /// default for the reason `windowLength` is: an older `last-known.json` has no such key.
    var allowance: CreditPool? = nil

    /// Spelled out for the decoder in the extension below. Encoding stays synthesized: an
    /// optional that is nil writes no key.
    enum CodingKeys: String, CodingKey {
        case id, label, utilization, resetsAt, kind, windowLength, credit, source, asOf, allowance
    }

    var clampedPercent: Double { max(0, min(100, utilization)) }

    /// Bonus quota pools (e.g. Anthropic's "…_promotional" windows). Informational:
    /// running one dry costs nothing, so they never drive the headline percent,
    /// the hero header, or threshold notifications — only their own row.
    var isPromotional: Bool {
        id.lowercased().contains("promo") || label.lowercased().contains("promo")
    }

    /// A prepaid credit pool: its figure is dollars, not a percent of a limit. The one
    /// place the test is written; every surface that sets credit pools apart asks this.
    var isCreditPool: Bool { credit != nil }

    /// The pools that never drive the headline, the hero or a threshold alert: a
    /// promotional bonus, or a prepaid credit pool. Neither is a limit — running one
    /// dry costs nothing, or hands over to the plan's own windows.
    var isBonusPool: Bool { isPromotional || isCreditPool }

    /// Total length of this rate-limit window. The provider's own figure wins;
    /// the id/kind inference is a fallback for Anthropic's windows, which the
    /// usage API never states a length for. Inferring alone made every
    /// model-scoped window a week — wrong for a daily per-model quota, whose
    /// pace indicator then read as barely-started all day.
    /// nil when the length is neither reported nor inferable.
    var windowDuration: TimeInterval? {
        if let windowLength, windowLength > 0 { return windowLength }
        if id == "five_hour" || kind == .session { return 5 * 3600 }
        if id.hasPrefix("seven_day") || kind == .weekly || kind == .modelSpecific { return 7 * 24 * 3600 }
        return nil
    }

    /// Fraction of the window already elapsed (0...1), derived from resetsAt.
    /// Lets the UI show usage against "even pace": 60% used at 90% elapsed is fine,
    /// 60% used at 20% elapsed is trouble. nil when reset time or length is unknown,
    /// or when the remaining time exceeds the inferred length (inference was wrong).
    func elapsedFraction(now: Date = Date()) -> Double? {
        guard resetsAt < .distantFuture, let duration = windowDuration else { return nil }
        let remaining = resetsAt.timeIntervalSince(now)
        guard remaining > 0, remaining <= duration else { return nil }
        return 1 - remaining / duration
    }
}

/// Reading a bucket a later build wrote (session ruling 2026-11-02): a `source` this build
/// does not know — or not a string at all — is no source, never a failed file;
/// `LastKnownStore` would otherwise lose every provider's last-known numbers. Every other
/// key decodes as the synthesized decoder did. In an extension so the memberwise
/// initializer every provider and test uses survives (the `StatusSnapshot` pattern).
extension UsageBucket {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let spelled = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? nil
        self.init(
            id: try c.decode(String.self, forKey: .id),
            label: try c.decode(String.self, forKey: .label),
            utilization: try c.decode(Double.self, forKey: .utilization),
            resetsAt: try c.decode(Date.self, forKey: .resetsAt),
            kind: try c.decode(BucketKind.self, forKey: .kind),
            windowLength: try c.decodeIfPresent(TimeInterval.self, forKey: .windowLength),
            credit: try c.decodeIfPresent(CreditPool.self, forKey: .credit),
            source: spelled.flatMap(ReadingSource.init(rawValue:)),
            asOf: try c.decodeIfPresent(Date.self, forKey: .asOf),
            allowance: try c.decodeIfPresent(CreditPool.self, forKey: .allowance)
        )
    }
}

struct ExtraUsage: Equatable, Sendable, Codable {
    let isEnabled: Bool
    let monthlyLimit: Double
    let usedCredits: Double
    let utilization: Double
}

enum ServiceState: String, Sendable, Codable {
    case ok
    case notSignedIn
    case notRunning
    /// The provider's app is open, but its limits cannot be read (Antigravity 2.34 and
    /// later without `agy`; spec 2026-12-23-backlog-closure § P7). As quiet as `notRunning`.
    case unavailable
    case error
}

/// Why a provider is signed out, when it can say (spec 2026-10-25 § Design › Package 2,
/// Sign in). Claude sets it, and the way out the popover and Settings offer follows from
/// it. It lives on the snapshot only: `status.json`, the CLI and MCP never carry it.
enum SignedOutReason: String, Equatable, Sendable {
    /// No sign-in anywhere Claude Code keeps one.
    case notFound
    /// The token stopped working and Claude Code did not renew it.
    case expired
    /// The sign-in is there, but reading it needs a permission Omelette does not have.
    case denied
    /// The sign-in is there and cannot be read or decoded.
    case unreadable
}

struct ServiceSnapshot: Equatable, Sendable, Identifiable {
    let id: String
    let displayName: String
    let icon: String
    let plan: String?
    let accountLabel: String?
    let buckets: [UsageBucket]
    let extraUsage: ExtraUsage?
    let weekCost: Double?
    let state: ServiceState
    let stateMessage: String?
    let fetchedAt: Date
    /// After a 429, how many seconds to wait before polling again. nil = no backoff.
    var retryAfter: TimeInterval? = nil
    /// Set by `AppState.retainingLastGoodServices` and `AppState.seededSnapshot` on a
    /// service whose numbers were carried over from an earlier reading rather than
    /// reported by this poll. Windows need no such flag — a failing provider never
    /// reports one — but dollars do: Grok keeps its live local spend on a failed poll
    /// (`GrokProvider`), so a failed service with dollars and no windows is retained only
    /// when this says so.
    var isCarriedOver: Bool = false
    /// Why a signed-out service is signed out; nil for every other state and for a provider
    /// that does not say. Retention carries it with the state it explains.
    var signedOutReason: SignedOutReason? = nil

    /// Something to draw: a window, or — for a windowless pay-as-you-go account — the
    /// week's dollars. What retention and `LastKnownStore` count as a reading.
    var hasContent: Bool { !buckets.isEmpty || (weekCost ?? 0) > 0 }

    /// The windows a surface may list as percentages: every bucket but a prepaid credit
    /// pool, whose figure is dollars and whose row is the provider tab's spend card.
    /// Promotional pools stay; each surface already places them last or dims them.
    var percentWindows: [UsageBucket] { buckets.filter { !$0.isCreditPool } }

    /// The prepaid credit pools, in the provider's order: the dollar rows on the provider
    /// tab's spend card and in the Overview's legend. A pool at 0 % is listed too: it is
    /// money the account has.
    var creditPools: [UsageBucket] { buckets.filter(\.isCreditPool) }

    /// The number the menu bar shows: the worst *core* constraint. Bonus pools don't
    /// count — a free promo shouldn't scream "almost at the limit", and a prepaid
    /// credit pool ("Cloud session credits") is money the account has: when it runs
    /// dry the plan's windows take over. Model-scoped windows (an "Opus only" /
    /// "Fable only" cap) inform their own row without driving the headline — the
    /// all-models weekly is "the" limit. An Enterprise spend limit does count. Scoped
    /// windows lead only when nothing else is left, bonus pools only when they are all
    /// the account has.
    var headlinePercent: Double {
        var candidates = buckets
            .filter { !$0.isBonusPool && $0.kind != .modelSpecific }
            .map(\.clampedPercent)
        if let extra = extraUsage, extra.isEnabled {
            candidates.append(max(0, min(100, extra.utilization)))
        }
        if candidates.isEmpty {
            candidates = buckets.filter { !$0.isBonusPool }.map(\.clampedPercent)
        }
        if candidates.isEmpty {
            candidates = buckets.map(\.clampedPercent)
        }
        return candidates.max() ?? 0
    }

    /// The service failed but still has numbers on screen: this session's previous
    /// poll — or, after a relaunch, `LastKnownStore` — kept the last good reading.
    /// One predicate for what every surface says of the provider: its state, its
    /// dollars. A window's number is asked for by itself (`isLastKnown(_:now:)`).
    /// A pay-as-you-go account's carried-over spend counts as well, so it dims like
    /// any other last-known number.
    var isRetained: Bool { state != .ok && (!buckets.isEmpty || isCarriedOver) }

    /// Whether one window's number is last known. A window that carries its own date was fed by
    /// Claude Code's status line and is as old as that reading, whatever became of the provider's
    /// own fetch: live for an hour, the widget's rule and its bound (`WidgetEntryRules.isLastKnown`),
    /// and only until its reset: the number of a window that has reset is the window before's, which
    /// the widget dims too (`hasReset`). Any other window of a retained provider is last known.
    func isLastKnown(_ bucket: UsageBucket, now: Date = Date()) -> Bool {
        guard isRetained else { return false }
        guard let readAt = bucket.asOf, bucket.resetsAt > now else { return true }
        return !WidgetMoment(updatedAt: now, now: now).isRecent(readAt)
    }

    /// When a last-known window's number was true: its own reading's date where it has one, else the
    /// provider's, as the widget dates its rows. nil while the window is live.
    func lastKnownAt(_ bucket: UsageBucket, now: Date = Date()) -> Date? {
        isLastKnown(bucket, now: now) ? bucket.asOf ?? fetchedAt : nil
    }

    /// When the provider's one number (`headlinePercent`) was true; nil while it is live. The window
    /// behind that number decides (`WindowRanking.heroBucket`, the same choice), and the provider where
    /// it has no window.
    func headlineLastKnownAt(now: Date = Date()) -> Date? {
        guard let window = WindowRanking.heroBucket(for: self) else { return retainedAt }
        return lastKnownAt(window, now: now)
    }

    /// When the retained numbers were last true. nil for a live service — it has
    /// nothing to stamp.
    var retainedAt: Date? { isRetained ? fetchedAt : nil }

    /// The week's dollars a windowless account shows where a window would go: live for
    /// a healthy service, last known — and drawn dimmed — for a retained one. nil for a
    /// failed service with nothing carried over, and when there is no spend.
    var spendHeadline: Double? {
        guard state == .ok || isRetained, let cost = weekCost, cost > 0 else { return nil }
        return cost
    }
}

/// Enterprise/Team accounts know extra usage as their spend limit;
/// subscription accounts as prepaid extra credits. Same API field either way.
func extraUsageTitle(plan: String?) -> String {
    let plan = plan ?? ""
    return plan.contains("Enterprise") || plan.contains("Team") ? "Spend limit" : "Extra usage credits"
}

/// What a provider said when a poll failed, and which provider it was: under one "Can't refresh"
/// for the whole island the sentence alone names nobody (spec 2026-12-23 UX pass § U2, O24).
struct PollFailure: Equatable, Sendable {
    let provider: String
    let message: String

    /// "Claude: Rate limited by usage API"; the message alone where it names the provider itself;
    /// nil when there is nothing in it.
    var line: String? {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return text.hasPrefix(provider) ? text : "\(provider): \(text)"
    }
}

struct UsageSnapshot: Equatable, Sendable {
    let services: [ServiceSnapshot]
    let fetchedAt: Date
    let isStale: Bool
    /// The first failing provider of the poll with something to say, and what it said
    /// (`ProviderCoordinator.failure(in:)`).
    let lastError: PollFailure?

    static let empty = UsageSnapshot(
        services: [],
        fetchedAt: Date(timeIntervalSince1970: 0),
        isStale: true,
        lastError: nil
    )

    var headlinePercent: Double {
        services.map(\.headlinePercent).max() ?? 0
    }

    var hasAnyData: Bool {
        services.contains(where: { !$0.buckets.isEmpty })
    }
}
