import Foundation

/// Which provider the island's Dashboard button takes along (spec 2026-12-23 UX pass § U3, O10).
/// One the Dashboard has nothing for yet is healed back by `DashboardState`, as any stale selection.
enum DashboardOpenRules {
    /// `shown`: the providers on the island. nil leaves the Dashboard's own choice.
    static func provider(page: IslandNavigation.Page, shown: [String]) -> String? {
        switch page {
        case .provider(let id): return shown.contains(id) ? id : nil
        case .all: return ProviderGridRules.providerPageIsHome(count: shown.count) ? shown.first : nil
        }
    }
}
