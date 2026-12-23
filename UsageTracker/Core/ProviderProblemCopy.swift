import Foundation

/// The words of the "provider problems" notification (spec 2026-12-23 UX pass § U2, O12), and the
/// identifier that carries the page a click on it opens.
enum ProviderProblemCopy {
    struct Banner: Equatable, Sendable {
        let title: String
        let body: String
        /// Whose page a click opens: the first provider named.
        let serviceID: String
        /// Its own for every notification, so a later one does not take an earlier one's place.
        let identifier: String
    }

    private static let identifierPrefix = "provider-problem:"

    /// "Claude: sign-in expired", "Codex can't be read", "Claude, Codex and Grok can't be read";
    /// nil for no provider. Several share the words that are true of them all.
    static func banner(for services: [ServiceSnapshot], at now: Date) -> Banner? {
        guard let first = services.first else { return nil }
        let isOne = services.count == 1
        return Banner(
            title: isOne ? title(first) : "\(list(services.map(\.displayName))) can't be read",
            body: "\(isOne ? "Its" : "Their") limits are not being watched.",
            serviceID: first.id,
            identifier: "\(identifierPrefix)\(Int(now.timeIntervalSince1970)):\(first.id)"
        )
    }

    static func serviceID(fromIdentifier identifier: String) -> String? {
        guard identifier.hasPrefix(identifierPrefix) else { return nil }
        let parts = identifier.dropFirst(identifierPrefix.count)
            .split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[1].isEmpty else { return nil }
        return String(parts[1])
    }

    /// A reason is named only where the provider gave one: Codex and Grok answer every failure as
    /// signed out.
    private static func title(_ service: ServiceSnapshot) -> String {
        let name = service.displayName
        guard service.state == .notSignedIn, let reason = service.signedOutReason else { return "\(name) can't be read" }
        switch reason {
        case .expired: return "\(name): sign-in expired"
        case .notFound: return "\(name): signed out"
        case .denied, .unreadable: return "\(name): sign-in can't be read"
        }
    }

    /// "Claude, Codex and Grok".
    private static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
