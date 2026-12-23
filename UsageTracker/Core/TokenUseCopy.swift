import Foundation

/// One line of "Where the tokens went", as the card prints it.
struct TokenUseRow: Equatable, Identifiable, Sendable {
    let title: String
    /// "72%"
    let share: String
    /// Dollars or a count; nil where the share says it all.
    let detail: String?

    var id: String { title }

    /// The line as VoiceOver reads it: "Sub-agents: 72%, $17,903.40".
    var spoken: String { "\(title): " + [share, detail].compactMap { $0 }.joined(separator: ", ") }
}

/// Every string of Insights' "Where the tokens went" (spec 2026-12-23 features 4.5 § F3). It
/// says where the dollars went, never that they were wasted, and gives no advice.
enum TokenUseCopy {
    static let title = "Where the tokens went"

    /// "last 30 days", opposite the title.
    static let period = "last \(ActivityCardRule.thirtyDays) days"

    /// What the shares are of, and why they do not add up.
    static let caption = "Shares of what the last \(ActivityCardRule.thirtyDays) days cost at API list prices. "
        + "The lines overlap and do not add up to 100%."

    static let subAgents = "Sub-agents"
    static let rebuilds = "Rebuilding the cache after a break"
    static let largeContext = "Re-reading context above \(TokenUseRules.largeContext / 1_000)k tokens"

    /// The card's lines, in the spec's order. A line of nothing reads "0%"; the one for
    /// rebuilds is left out when the log carries no cache writes.
    static func rows(_ use: TokenUse, locale: Locale = .current) -> [TokenUseRow] {
        var rows = [TokenUseRow(
            title: subAgents, share: PercentDisplay.wholePercent(use.subAgentShare),
            detail: InsightsCopy.money(use.subAgents, locale: locale)
        )]
        if let rebuilt = use.rebuilds, let share = use.rebuildShare {
            rows.append(TokenUseRow(
                title: rebuilds, share: PercentDisplay.wholePercent(share),
                detail: times(rebuilt.count, locale: locale)
            ))
        }
        rows.append(TokenUseRow(
            title: largeContext, share: PercentDisplay.wholePercent(use.largeContextShare), detail: nil
        ))
        return rows
    }

    /// "418 times" / "1 time", grouped in the viewer's locale.
    static func times(_ count: Int, locale: Locale = .current) -> String {
        count == 1 ? "1 time" : "\(count.formatted(.number.locale(locale))) times"
    }
}
