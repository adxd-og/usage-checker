import CryptoKit
import Foundation

/// The one door to Brioche's preferences (spec 2026-12-23 backlog closure § P8, line 76): the app's
/// code never names `UserDefaults.standard`, and a view's `@AppStorage` names this store.
///
/// A test host is the app's own bundle, so its `UserDefaults.standard` is the domain the installed app
/// keeps its owner's settings in. A test that wrote there and died before putting them back left the
/// installed app with the test's values (2026-12-24). A host has a suite of its own instead.
enum AppDefaults {
    enum Domain: Equatable, Sendable {
        /// `UserDefaults.standard`: where the settings have always been.
        case app
        /// A suite named after where the host stands, so two checkouts tested at once share nothing.
        case testHost(suite: String)
    }

    /// Where this process keeps its preferences, decided once.
    static let current = domain(
        isDebugBuild: Updater.isDebugBuild,
        isRunningTests: AppEnvironment.isRunningTests,
        bundlePath: Bundle.main.bundlePath
    )

    /// Opened, and in a test host emptied, at the first use. `UserDefaults` may be used from any
    /// thread; only its declaration does not say so to Swift.
    nonisolated(unsafe) static let store = open(current)

    /// The name `store`'s values are kept under, for `persistentDomain(forName:)`.
    static var domainName: String {
        switch current {
        case .app: return Bundle.main.bundleIdentifier ?? "com.usagetracker.app"
        case .testHost(let suite): return suite
        }
    }

    /// A suite takes both a Debug build and a running test. `@testable` needs a Debug build, so a
    /// release has no use for the second, and one that some process starts with XCTest's environment
    /// must not lose its owner's settings from sight.
    static func domain(isDebugBuild: Bool, isRunningTests: Bool, bundlePath: String) -> Domain {
        guard isDebugBuild, isRunningTests else { return .app }
        return .testHost(suite: suiteName(forHostAt: bundlePath))
    }

    /// One path is one name in every run (Swift's own `Hasher` starts from a new seed in each).
    static func suiteName(forHostAt path: String) -> String {
        let digest = SHA256.hash(data: Data(path.utf8))
        return "com.usagetracker.test-host." + digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The store of a domain. A suite is emptied as it is opened: whatever a run that crashed left in
    /// it is gone before the next one reads a setting.
    static func open(_ domain: Domain) -> UserDefaults {
        switch domain {
        case .app:
            return .standard
        case .testHost(let suite):
            guard let store = UserDefaults(suiteName: suite) else {
                fatalError("No preferences suite \(suite). A test host never falls back to the app's own.")
            }
            store.removePersistentDomain(forName: suite)
            return store
        }
    }
}
