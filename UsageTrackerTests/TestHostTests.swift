import AppKit
import XCTest
@testable import Omelette

/// Spec 2026-12-23 backlog closure § P8, line 76: a test run leaves the installed app's preferences
/// alone. SwiftUI keeps a window's frame in `UserDefaults.standard`, which in a test host is the app's
/// own domain: the empty Dashboard window every run opened left a frame there with no width.
final class TestHostTests: XCTestCase {
    /// Looks at the windows the host has; makes none.
    @MainActor
    func testATestHostOpensNoDashboardWindow() {
        let dashboards = NSApp.windows.filter { $0.title == "Brioche" || $0.frameAutosaveName == "dashboard" }
        XCTAssertEqual(dashboards.map { "\($0.title) · \($0.frameAutosaveName) · \($0.frame)" }, [])
    }
}
