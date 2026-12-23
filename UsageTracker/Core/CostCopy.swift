import Foundation

/// The words that keep Omelette's dollar figures honest.
///
/// Every dollar figure in this app is computed from the CLIs' own local logs at
/// models.dev list prices. On a subscription that number is what the same tokens
/// *would* cost through the API — it is not the subscription's bill, and people who
/// read it as one either panic or stop trusting the app. One sentence, said once per
/// surface, is the whole fix.
enum CostCopy {
    /// Windows Omelette invents from a budget the user typed into Settings, rather
    /// than ones a provider reported. They must not make a pay-as-you-go account
    /// look like a subscription — see `AppState.applyPayAsYouGo`, which is what
    /// creates this bucket.
    static let syntheticBucketIDs: Set<String> = ["claude_weekly_budget"]

    static let apiEquivalent = "API-equivalent cost of your CLI usage — not what your subscription bills."

    /// The short form, for a notification body that has no room for the sentence —
    /// `CLIText`'s constant, so the notification and `omelette status` say it alike.
    static let apiEquivalentSuffix = CLIText.apiEquivalentSuffix

    /// nil for a pay-as-you-go account: there the dollars really are what gets billed,
    /// and a disclaimer would be worse than nothing.
    static func apiEquivalentCaption(isPayAsYouGo: Bool) -> String? {
        isPayAsYouGo ? nil : apiEquivalent
    }

    /// The caption for one provider's dollars on a dashboard page, where the provider
    /// may be missing from the snapshot (disabled, or not polled yet). An account that
    /// is not known to be pay-as-you-go gets the caption: saying "API-equivalent" of a
    /// bill is a smaller error than presenting an estimate as one.
    static func apiEquivalentCaption(for service: ServiceSnapshot?) -> String? {
        apiEquivalentCaption(isPayAsYouGo: service.map(isPayAsYouGo) ?? false)
    }

    /// Providers whose dollars from a local log are an API-list-price equivalent whatever
    /// windows they report: the one place that says so. Mistral's vibe spends the plan's
    /// allowance, so its local dollars are never what Mistral bills; with no window to show
    /// (no key, a 403, a 404, no `_budget`, a Free plan) the rule below would publish them as
    /// the bill (spec 2026-11-10 Mistral provider § Local usage (P2), Dollars). Both
    /// pay-as-you-go rules (this one and `StatusFileWriter.isPayAsYouGo`) and the widget's
    /// spend line (`WidgetBridge.spendLine`) ask here first.
    static let alwaysAPIEquivalent: Set<String> = [MistralProvider.serviceID]

    /// Pay-as-you-go: the provider reports no rate-limit window of its own. That is
    /// exactly the shape `AppState.applyPayAsYouGo` keys off (Enterprise API billing
    /// returns no windows), and the only windows such an account can have are the
    /// synthetic ones above. Never for a provider in `alwaysAPIEquivalent`.
    static func isPayAsYouGo(_ service: ServiceSnapshot) -> Bool {
        if alwaysAPIEquivalent.contains(service.id) { return false }
        // No window at all says "pay-as-you-go" only from a provider that is answering:
        // a signed-out or failing subscription has no windows either, and calling its
        // local dollars a bill would drop the API-equivalent caption exactly when the
        // numbers are least certain.
        if service.buckets.isEmpty { return service.state == .ok }
        return service.buckets.allSatisfy { syntheticBucketIDs.contains($0.id) }
    }

    /// Whether a provider's local dollars carry the mark on a surface with no room for the sentence:
    /// the menu bar's tooltip and pill, the floating window (spec 2026-12-23 UX pass § U2, S10). The
    /// same answer as the sentence on the provider's page (`ProviderGridRules.spendCaption`): all
    /// but an account that is billed by use.
    static func marksDollars(of service: ServiceSnapshot) -> Bool {
        !isPayAsYouGo(service)
    }

    /// "$3.90 (API-equivalent)", or "$3.90" for a bill: where the word fits.
    static func worded(_ dollars: String, of service: ServiceSnapshot) -> String {
        marksDollars(of: service) ? "\(dollars) \(apiEquivalentSuffix)" : dollars
    }

    /// "≈$3.9", or "$3.9" for a bill: the status line's sign, where only a sign fits.
    static func marked(_ dollars: String, of service: ServiceSnapshot) -> String {
        marksDollars(of: service) ? StatusLineText.apiEquivalentMarker + dollars : dollars
    }

    /// "API-equivalent spend", or "spend" for a bill: the noun in front of a figure in a sentence.
    static func spendNoun(of service: ServiceSnapshot) -> String {
        marksDollars(of: service) ? "API-equivalent spend" : "spend"
    }

    /// "Last 7 days $12.40": the floating panel's one line for a healthy account with
    /// no window (`FloatingMiniLayout.spendText` adds the mark), and the All tab's tile for the
    /// same snapshot, which has a caption of its own.
    static func lastSevenDays(_ dollars: Double) -> String {
        "Last 7 days \(MoneyCopy.cents(dollars))"
    }
}
