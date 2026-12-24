import Foundation
@testable import Omelette

/// Puts the test host's own preferences back after a test that wrote settings to them. One host runs
/// every test over one `SettingsStore.shared`, so a test that changes a setting takes a snapshot first
/// and hands it back here, or the next test starts from what it left.
///
/// The app's own preferences, the settings of whoever runs the tests, are never written: a host keeps
/// its own in a suite (`AppDefaults`), and a host that does not is stopped here before the test writes.
enum AppDomainRestore {
    /// Where the installed app keeps its settings, on this Mac too.
    private static let appDomain = "com.usagetracker.app"

    /// The host's preferences as they stand.
    static func snapshot() -> [String: Any]? {
        hostStore.persistentDomain(forName: AppDefaults.domainName)
    }

    /// Writes `saved` back; with nothing saved, the host's preferences are left empty.
    static func restore(_ saved: [String: Any]?) {
        hostStore.setPersistentDomain(saved ?? [:], forName: AppDefaults.domainName)
    }

    /// What the installed app's preferences hold under `key`. Read, never written.
    static func appsOwnValue(_ key: String) -> NSObject? {
        UserDefaults.standard.persistentDomain(forName: appDomain)?[key] as? NSObject
    }

    private static var hostStore: UserDefaults {
        precondition(
            AppDefaults.store !== UserDefaults.standard && AppDefaults.domainName != appDomain,
            "The test host keeps its preferences in the app's own domain: no test may write there"
        )
        return AppDefaults.store
    }
}
