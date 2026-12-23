import Foundation
import ServiceManagement

/// macOS's answer about Brioche as a login item (spec 2026-12-23 UX pass § U3, O14).
enum LoginItemStatus: Equatable, Sendable {
    case enabled
    /// Registered, and switched off or never approved in System Settings.
    case requiresApproval
    case notRegistered
    /// What `SMAppService.mainApp` also answers for a copy that was never registered.
    case notFound

    init(_ status: SMAppService.Status) {
        switch status {
        case .enabled: self = .enabled
        case .requiresApproval: self = .requiresApproval
        case .notFound: self = .notFound
        case .notRegistered: self = .notRegistered
        @unknown default: self = .notRegistered
        }
    }
}

/// The login item as this app uses it, so a test can stand in for macOS.
@MainActor
struct LoginItemClient {
    var status: @MainActor () -> LoginItemStatus
    var register: @MainActor () throws -> Void
    var unregister: @MainActor () throws -> Void
    var openSystemSettings: @MainActor () -> Void

    static let live = LoginItemClient(
        status: { LoginItemStatus(SMAppService.mainApp.status) },
        register: { try SMAppService.mainApp.register() },
        unregister: { try SMAppService.mainApp.unregister() },
        openSystemSettings: { SMAppService.openSystemSettingsLoginItems() }
    )
}

enum LoginItemCopy {
    static let needsApproval = "Needs approval in Login Items"
    static let openButton = KeepAwakeCopy.openLoginItemsButton

    static func failure(_ detail: String?) -> String {
        detail.map { "macOS did not change it: \($0)" } ?? "macOS did not change it."
    }
}

enum LoginItemRules {
    enum Change: Equatable, Sendable {
        case register, unregister, nothing
    }

    /// Registered. An item that waits for approval is, and its note says what is missing.
    static func isOn(_ status: LoginItemStatus) -> Bool {
        status == .enabled || status == .requiresApproval
    }

    /// What a toggle asks of macOS. An item waiting for approval is registered already.
    static func change(status: LoginItemStatus, wantsOn: Bool) -> Change {
        switch (wantsOn, status) {
        case (true, .notRegistered), (true, .notFound): return .register
        case (false, .enabled), (false, .requiresApproval): return .unregister
        case (true, .enabled), (true, .requiresApproval), (false, .notRegistered), (false, .notFound): return .nothing
        }
    }

    static func note(_ status: LoginItemStatus) -> String? {
        status == .requiresApproval ? LoginItemCopy.needsApproval : nil
    }

    /// The line after a toggle, by the status read back: nil when it is as asked. `register` throws
    /// where macOS wants approval too; the item is on then, and the note says it better.
    static func error(status: LoginItemStatus, wantedOn: Bool, detail: String?) -> String? {
        isOn(status) == wantedOn ? nil : LoginItemCopy.failure(detail)
    }

    /// The app runs from a mounted volume or from where macOS translocates a quarantined copy:
    /// neither path is there at the next login.
    static func isTemporaryCopy(bundlePath: String) -> Bool {
        bundlePath.hasPrefix("/Volumes/") || bundlePath.contains("/AppTranslocation/")
    }
}

/// Launch at login, as macOS holds it. Settings › General and the tour's last page share one.
@MainActor
final class LoginItemModel: ObservableObject {
    static let shared = LoginItemModel(client: .live)

    @Published private(set) var status: LoginItemStatus
    /// What the last toggle could not do.
    @Published private(set) var error: String?
    private let client: LoginItemClient

    init(client: LoginItemClient) {
        self.client = client
        status = client.status()
    }

    var isOn: Bool { LoginItemRules.isOn(status) }

    /// Read again: the user may have changed it in System Settings.
    func refresh() {
        let now = client.status()
        if now != status { error = nil }
        status = now
    }

    func set(_ wantsOn: Bool) {
        var detail: String?
        do {
            switch LoginItemRules.change(status: client.status(), wantsOn: wantsOn) {
            case .register: try client.register()
            case .unregister: try client.unregister()
            case .nothing: break
            }
        } catch {
            detail = error.localizedDescription
        }
        status = client.status()
        self.error = LoginItemRules.error(status: status, wantedOn: wantsOn, detail: detail)
    }

    func openSystemSettings() {
        client.openSystemSettings()
    }
}
