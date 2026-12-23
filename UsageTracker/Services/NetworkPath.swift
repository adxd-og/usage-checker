import Foundation
import Network
import os

/// Whether the Mac has a network at all. A provider that fails without one has not stopped
/// answering: nobody asked it (`ProviderWatch`, spec 2026-12-23 UX pass § U2, O12).
final class NetworkPath: Sendable {
    static let shared = NetworkPath()

    private let monitor = NWPathMonitor()
    /// Yes until macOS says otherwise: a missing reading must not hide a provider's problem.
    private let online = OSAllocatedUnfairLock(initialState: true)

    private init() {}

    var isOnline: Bool { online.withLock { $0 } }

    /// Called once at launch.
    func start() {
        let online = online
        monitor.pathUpdateHandler = { path in
            let isOnline = NetworkPath.isOnline(path.status)
            online.withLock { $0 = isOnline }
        }
        monitor.start(queue: DispatchQueue(label: "com.usagetracker.network-path"))
    }

    static func isOnline(_ status: NWPath.Status) -> Bool {
        status != .unsatisfied
    }
}
