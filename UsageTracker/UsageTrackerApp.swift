import SwiftUI
import AppKit

/// True while the app is running only as a host for the unit-test bundle.
///
/// Everything the app does at launch — polling, the status item, the notification
/// authorization prompt, the CLI-log scan behind the dashboard — is a side effect a
/// test run must not trigger; a permission dialog in particular would block the run.
enum AppEnvironment {
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || NSClassFromString("XCTestCase") != nil
}

@main
struct UsageTrackerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    /// No HTTP cache before anything of ours can make a request (spec 2026-11-11 no URL
    /// cache § Where it runs): this runs ahead of the delegate's launch work, and the
    /// delegate's own stored properties start empty. `apply()` does nothing under tests.
    init() {
        NetworkCachePolicy.apply()
    }

    var body: some Scene {
        Window("Brioche", id: "dashboard") {
            if !AppEnvironment.isRunningTests {
                DashboardWindow(appState: AppState.shared)
            }
        }
        // The dashboard draws its own chrome: the sidebar reaches up under the traffic
        // lights and no title bar shows (liquid-glass spec § Components, "Sidebar").
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        // A test host opens no window: SwiftUI would keep its frame and its saved state under the
        // app's own identifier, which is the installed app's.
        .defaultLaunchBehavior(AppEnvironment.isRunningTests ? .suppressed : .automatic)
        .restorationBehavior(AppEnvironment.isRunningTests ? .disabled : .automatic)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Brioche") {
                    NSApp.orderFrontStandardAboutPanel(nil)
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("Refresh now") {
                    AppState.shared.refreshNow()
                }
            }
        }

        Settings {
            SettingsView()
        }
        // Settings draws its own chrome as the dashboard does: the sidebar reaches up under
        // the traffic lights and no title bar shows (liquid-glass spec § Design → Settings).
        // The window takes each tab's height from the view.
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var island: IslandController?
    private var statusBar: StatusBarController?
    private var hotkeys: HotkeyController?
    private var activationPolicy: ActivationPolicyController?
    private lazy var onboarding = OnboardingWindowController()
    private var replayObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        guard !AppEnvironment.isRunningTests else { return }
        activationPolicy = ActivationPolicyController()
        let island = IslandController()
        self.island = island
        self.statusBar = StatusBarController(island: island)
        AppState.shared.bootstrap()
        // Hook → app channel: helper symlink + Unix socket. Started after bootstrap
        // so a hook that fires during launch never beats the poll's first snapshot.
        AgentChannel.shared.start()
        // `brioche` and `omelette` on the user's PATH point at these links; refreshing them here is what
        // survives moving the app to /Applications or updating it in place. Its own
        // statement rather than a line inside AgentChannel: the CLI has nothing to do
        // with the hook socket, and a failure here must not take the socket with it.
        do {
            try AgentPaths.refreshCLISymlinks()
        } catch {
            NSLog("[UT] CLI symlink refresh failed: %@", String(describing: error))
        }
        // Presence for held permission requests: which app is in front, lock/sleep,
        // and the activation that releases a hold when the user returns to the terminal.
        PresenceMonitor.shared.start()
        // The keys, each taken only while its switch is on (Settings › Integrations and General). After
        // the island they open and the monitor that knows the lock.
        let hotkeys = HotkeyController.live(island: island)
        hotkeys.watch(agents: AgentSessionStore.shared.$sessions)
        hotkeys.watch(
            pending: PermissionBroker.shared.$pending,
            answers: SettingsStore.shared.$answerHotkeysEnabled,
            island: SettingsStore.shared.$islandHotkeyEnabled
        )
        self.hotkeys = hotkeys
        // Delegate and category first: an authorization prompt can be answered, and
        // a notification acted on, before the next statement would have run.
        UsageNotifier.shared.startAgentNotifications()
        // Which hooks the installed Claude Code may get. The buttons that write them give it the
        // base set until the answer is here.
        if AgentHooksPrompt.claudeIsPresent() {
            Task { await ClaudeHookSupport.shared.refresh() }
        }
        // The permission, once the tour is over, then the hooks offer for someone already
        // running Claude Code without them: its Enable action needs the category above.
        let hasSeenOnboarding = SettingsStore.shared.hasSeenOnboarding
        Task { @MainActor in
            await NotificationLaunch.run(
                hasSeenOnboarding: hasSeenOnboarding, client: .live,
                promptForHooks: { UsageNotifier.shared.promptForHooksIfNeeded() }
            )
        }
        scheduleOnboardingIfNeeded()
        FloatingWindowController.shared.reopenIfItWasOpen()
        // Last of the three: a launch that opens the tour or the island leaves What's new to the next.
        let islandOpened = island.openIfTheUpdateTookTheItem()
        Task { @MainActor in
            await WhatsNewWindowController.shared.appLaunched(
                hasSeenOnboarding: hasSeenOnboarding, islandOpened: islandOpened
            )
        }
        replayObserver = NotificationCenter.default.addObserver(
            forName: .replayOnboarding, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.openOnboarding()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Unlinks the socket file so a helper spawned after we quit fails fast
        // (ECONNREFUSED on a stale path would still be within budget, but a
        // missing file is the cleaner signal).
        AgentChannel.shared.stop()
        // A background agy run (Antigravity closed) must not outlive the app.
        ChildProcessRegistry.shared.terminateAll()
        flushCostCache()
    }

    /// The cost cache is written at most every five minutes, so up to five minutes of
    /// turns are usually still only in memory when the app quits — re-parsing them
    /// costs the next launch the very seconds the cache exists to save.
    ///
    /// The wait blocks the main thread, which is the only way the write lands: nothing
    /// after `applicationWillTerminate` returns is guaranteed to run. `JSONLAggregator`
    /// is a plain actor with no main-actor hop anywhere in its save path, so the task
    /// makes progress on the cooperative pool while we wait and cannot deadlock against
    /// us. Two seconds is the budget — encoding the largest cache measured here takes
    /// about 350 ms — and expiring it only means a colder next launch.
    ///
    /// `willTerminateNotification` fires at the same moment and would need the same
    /// blocking wait, so it buys nothing over doing it where the rest of the teardown
    /// already lives.
    private func flushCostCache() {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await JSONLAggregator.shared.flushCache()
            done.signal()
        }
        if done.wait(timeout: .now() + 2) == .timedOut {
            NSLog("[UT] cost cache flush did not finish within 2s; skipping it")
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A click on a notification or a double click on the app in Finder (notch-island spec
    /// 2026-10-29 § 3.1, Reopen): with no window on screen it opens the island, never the
    /// hidden Dashboard. A click on the Dock icon brings the window back (`ReopenRules`).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let action = ReopenRules.action(
            hasVisibleWindows: flag, hasDockIcon: NSApp.activationPolicy() == .regular
        )
        if action == .openIsland {
            island?.handle(.notification(pointer: NSEvent.mouseLocation))
        }
        return action.appKitHandlesReopen
    }

    private func scheduleOnboardingIfNeeded() {
        guard !SettingsStore.shared.hasSeenOnboarding else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            Task { @MainActor [weak self] in
                self?.openOnboarding()
            }
        }
    }

    @MainActor
    func openOnboarding() {
        onboarding.show()
    }
}
