import AppKit

/// "Jump to session": put the window the agent is running in back in front of
/// the user. Best case that is the exact terminal tab; worst case it is the
/// project folder in Finder. No failure interrupts anyone with an alert; the
/// session's row says it for a moment (`AgentRowTraces`). Half a jump (the app is
/// frontmost, the tab is not) is still most of the value and counts as one.
enum SessionActivator {
    static let terminalBundleID = "com.apple.Terminal"
    static let iTermBundleID = "com.googlecode.iterm2"
    /// Omelette activating itself is asynchronous: after a refused hand-over the jump looks for
    /// Omelette's activation every 50 ms, for at most half a second, before it hands it on again.
    static let selfActivationChecks: [TimeInterval] = Array(repeating: 0.05, count: 10)
    /// Activation is asynchronous: a jump looks at the app in front after each of these waits and
    /// calls itself a failure after the last (P0 run 1: every route had its target in front 300 ms
    /// after the request).
    static let landingChecks: [TimeInterval] = [0.3, 0.3]

    /// A cmux tab's whole address. cmux exposes no tty and no per-tab pid, so this is
    /// the only way to name the tab a session is running in.
    struct CmuxTarget: Equatable {
        let workspace: UUID
        let surface: UUID
        /// What the shell exported; nil when it exported none. `CmuxSocket.paths` says
        /// where else to look.
        let socketPath: String?
    }

    /// A cmux session: the helper found both ids in the shell's environment. The
    /// bundle id alone is not enough — a cmux window whose environment carries no ids
    /// has nothing to address, and the app activation below is the whole jump there.
    /// cmux exports both ids as UUIDs. One that is not names no tab and is not sent; the
    /// session is cmux's all the same (`isCmuxSession`).
    static func cmuxTarget(for host: AgentHostInfo) -> CmuxTarget? {
        guard let workspace = host.cmuxWorkspace.flatMap({ UUID(uuidString: $0) }),
              let surface = host.cmuxSurface.flatMap({ UUID(uuidString: $0) })
        else { return nil }
        let socket = host.cmuxSocket.flatMap { $0.isEmpty ? nil : $0 }
        return CmuxTarget(workspace: workspace, surface: surface, socketPath: socket)
    }

    /// What a click asks cmux, and where it looks for cmux, in order.
    struct CmuxRequest: Equatable, Sendable {
        let lines: [String]
        let paths: [String]
    }

    /// nil without an address: there is nothing to ask for.
    static func cmuxRequest(
        for target: CmuxTarget?,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> CmuxRequest? {
        guard let target else { return nil }
        return CmuxRequest(
            lines: CmuxRPC.requests(workspace: target.workspace, surface: target.surface),
            paths: CmuxSocket.paths(reported: target.socketPath, home: home)
        )
    }

    /// The helper found both ids in the shell's environment, whatever they look like. cmux
    /// comes forward for such a session also when they name no tab.
    static func isCmuxSession(_ host: AgentHostInfo) -> Bool {
        [host.cmuxWorkspace, host.cmuxSurface].allSatisfy { $0?.isEmpty == false }
    }

    /// A tmux pane's whole address, as the app uses it: the server's socket, the pane,
    /// and the tmux binary to run. Under tmux the helper reports no pid and no bundle
    /// id, so nothing else names the window this session is in.
    struct TmuxTarget: Equatable, Sendable {
        let socketPath: String
        let pane: String
        let binary: String
    }

    /// Where tmux is when the reported path is no use: the helper could not read the
    /// server's own path (the server had already gone, or the event came from an older
    /// helper), or `isTmuxBinary` did not accept what was reported. Homebrew first: that
    /// is where a tmux on this machine normally lives, and a GUI app's `PATH` has never
    /// heard of `/opt/homebrew/bin`.
    static let tmuxBinaryFallbacks = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]

    /// What a reported tmux binary has to be before a click runs it: an absolute path
    /// to something called exactly `tmux` that is an executable file on this disk. The
    /// helper reports `proc_pidpath` of the tmux server, which is all of that; an
    /// envelope that names anything else is not believed (spec 2026-11-10 hook input
    /// hardening § Design › Tmux address).
    static func isTmuxBinary(_ path: String, exists: (String) -> Bool) -> Bool {
        path.hasPrefix("/") && path.hasSuffix("/tmux") && exists(path)
    }

    /// A tmux session: the helper found both the socket and the pane. The pane has to
    /// be a pane id — it goes onto a command line — and a reported binary is used only
    /// when `isTmuxBinary` accepts it. Otherwise the guesses are tried, and if none of
    /// them is on the disk this is no target at all: running a binary we could not
    /// find is not a jump.
    static func tmuxTarget(
        for host: AgentHostInfo,
        binaryExists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> TmuxTarget? {
        guard let socketPath = host.tmuxSocket, !socketPath.isEmpty,
              let pane = host.tmuxPane, TmuxAddress.isPaneID(pane)
        else { return nil }
        if let binary = host.tmuxBinary, isTmuxBinary(binary, exists: binaryExists) {
            return TmuxTarget(socketPath: socketPath, pane: pane, binary: binary)
        }
        guard let binary = tmuxBinaryFallbacks.first(where: binaryExists) else { return nil }
        return TmuxTarget(socketPath: socketPath, pane: pane, binary: binary)
    }

    /// Which of the four ways to bring a session back, decided before anything is
    /// activated so the choice itself is a test rather than a screenshot.
    ///
    /// The order is the whole rule. cmux wins because tmux started inside cmux
    /// inherits the `CMUX_*` ids into the tmux server's environment, so both addresses
    /// arrive — and only cmux can select its own tab. tmux wins over a pid because
    /// under tmux the pid is precisely the terminal the parent walk could not find.
    /// A pid wins over the project folder, which identifies nothing but the project.
    enum Route: Equatable {
        /// nil: the ids name no tab. cmux comes forward and is asked for nothing.
        case cmux(CmuxTarget?)
        case tmux(TmuxTarget)
        case process(pid: Int32)
        case finder
    }

    static func route(
        for host: AgentHostInfo,
        tmuxBinaryExists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Route {
        if isCmuxSession(host) { return .cmux(cmuxTarget(for: host)) }
        if let target = tmuxTarget(for: host, binaryExists: tmuxBinaryExists) { return .tmux(target) }
        if let pid = host.pid { return .process(pid: pid) }
        return .finder
    }

    /// Why a jump had no terminal to go to.
    enum LostTerminal: Equatable, Sendable {
        /// One was known, and it does not run any more.
        case gone
        /// None is known: a row the scan found, hooks that named none (over ssh), a detached tmux.
        case unknown
    }

    /// What a jump came to, for the row's line and for the island.
    enum JumpOutcome: Equatable, Sendable {
        /// The session's app is in front.
        case landed
        /// No terminal to go to: Finder shows the project folder.
        case openedFolder(LostTerminal)
        /// No terminal to go to, and no folder either.
        case nothingToOpen(LostTerminal)
        /// The terminal runs, and it did not come forward.
        case stayedBehind
        /// cmux is in front, on whatever tab it had.
        case withoutTab
    }

    /// How far a jump got before anyone looked at the app in front.
    enum Brought: Equatable, Sendable {
        case asked(AgentHostInfo)
        /// cmux was asked to come forward and had not selected the session's tab.
        case withoutTab(AgentHostInfo)
        case refused
        case folder(LostTerminal)
        case nothing(LostTerminal)
    }

    /// Brings the session back and says on its row when that failed. `landed`, when given, hears
    /// whether the session's window came to the front (notch-island spec 2026-10-29 § 3.5, Jump from
    /// the island): from the non-activating island Omelette may not be the active app, so the
    /// activation's answer and the app in front afterwards are both checked; the island closes
    /// when it landed and stays, with the row's line, when it did not. For cmux without its tab it
    /// stays once in a launch (`AgentRowTraceRules.closesIsland`). Only the island gives `landed`.
    /// The work runs in one main-actor task, so the waits never block a click.
    @MainActor
    static func jump(to session: AgentSession, landed: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        Task { @MainActor in
            let brought = await bringBack(session)
            let ended = await outcome(of: brought) { target in
                await confirmLanding(
                    on: target,
                    frontmost: { PresenceMonitor.systemFrontmost() },
                    wait: { try? await Task.sleep(for: .seconds($0)) }
                )
            }
            guard let landed else {
                AgentRowTraces.shared.jumpEnded(ended, for: session.id)
                return
            }
            landed(AgentRowTraces.shared.islandJumpEnded(ended, for: session.id))
        }
    }

    /// Finder in front of everything is not the session, and neither is cmux on another tab: only
    /// the session's own window counts.
    @MainActor
    static func outcome(
        of brought: Brought, confirm: @MainActor (AgentHostInfo) async -> Bool
    ) async -> JumpOutcome {
        switch brought {
        case .asked(let target): return await confirm(target) ? .landed : .stayedBehind
        case .withoutTab(let target): return await confirm(target) ? .withoutTab : .stayedBehind
        case .refused: return .stayedBehind
        case .folder(let lost): return .openedFolder(lost)
        case .nothing(let lost): return .nothingToOpen(lost)
        }
    }

    /// cmux takes the window and the tab separately. An error, no answer in time, a socket of
    /// another user and ids nothing can be asked with all mean that nobody selected the tab.
    static func cmuxBrought(_ brought: Brought, tabSelected: Bool) -> Brought {
        guard case .asked(let app) = brought, !tabSelected else { return brought }
        return .withoutTab(app)
    }

    /// The host named its app, so an app that does not run any more is a terminal that is gone.
    /// Under cmux-hosted tmux, or over ssh, the helper names none: nothing is known to be gone.
    static func namesAnApp(_ host: AgentHostInfo) -> Bool {
        host.pid != nil || host.bundleID != nil
    }

    /// The session's window to the front by its route, or its folder when no terminal is left.
    @MainActor
    private static func bringBack(_ session: AgentSession) async -> Brought {
        switch route(for: session.host) {
        case .cmux(let target):
            return await bringCmuxForward(
                cmuxRequest(for: target),
                ask: { await CmuxSocket.ask($0.lines, at: $0.paths) }
            ) { (tabSelected: Bool) async -> Brought in
                guard let brought = await activate(pid: session.host.pid, bundleID: session.host.bundleID) else {
                    return namesAnApp(session.host) ? revealInFinder(session.cwd, .gone) : .refused
                }
                return cmuxBrought(brought, tabSelected: tabSelected)
            }
        case .tmux(let target):
            // Two short tmux calls and a walk up the client's parents, all off the
            // main actor; only the activation and the Apple Event come back here.
            guard let client = await TmuxJump.selectPane(target) else {
                // Nothing is attached: the session is running in a detached tmux
                // and there is no window to bring forward.
                return revealInFinder(session.cwd, .unknown)
            }
            let clientPID = client.pid
            let terminal = await Task.detached { HostWalk.describe(from: clientPID) }.value
            guard let brought = await activate(pid: terminal.pid, bundleID: terminal.bundleID) else {
                let host = AgentHostInfo(pid: terminal.pid, bundleID: terminal.bundleID, tty: terminal.tty)
                return namesAnApp(host) ? revealInFinder(session.cwd, .gone) : .refused
            }
            if let source = tmuxScript(bundleID: terminal.bundleID, client: client) { run(source) }
            return brought
        case .process(let pid):
            guard let app = NSRunningApplication(processIdentifier: pid) else {
                // The terminal has quit since the event; the folder is what is left.
                return revealInFinder(session.cwd, .gone)
            }
            // macOS 14 activation model: hand Omelette's own activation to the terminal;
            // `bringForward` takes Omelette's first when there was none to hand on, as from the
            // island. (`.activateIgnoringOtherApps` is deprecated on 14.)
            let brought = await bringForward(app)
            if let bundleID = app.bundleIdentifier,
               let tty = session.host.tty, !tty.isEmpty,
               let source = script(for: bundleID, tty: tty) {
                run(source)
            }
            return brought
        case .finder:
            return revealInFinder(session.cwd, .unknown)
        }
    }

    /// No terminal to go to: the project folder is the only thing left that still identifies the
    /// session.
    @MainActor
    private static func revealInFinder(_ cwd: String?, _ lost: LostTerminal) -> Brought {
        guard let folder = folderToOpen(cwd, exists: { FileManager.default.fileExists(atPath: $0) }) else {
            return .nothing(lost)
        }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
        return .folder(lost)
    }

    /// The folder to show; nil with none known, or with one that has been deleted since.
    static func folderToOpen(_ cwd: String?, exists: (String) -> Bool) -> URL? {
        guard let cwd, !cwd.isEmpty, exists(cwd) else { return nil }
        return URL(fileURLWithPath: cwd)
    }

    /// The AppleScript for a tmux jump. The tty is always the attached *client's* —
    /// this function cannot see `host.tty` on purpose, because the pane's tty belongs
    /// to the shell inside tmux and matches no tab in any terminal. `bundleID` is what
    /// the walk over the client's parents found; nil means no app to talk to, and
    /// under cmux-hosted tmux this branch never runs at all (the cmux ids win first).
    static func tmuxScript(bundleID: String?, client: TmuxJump.Client) -> String? {
        guard let bundleID else { return nil }
        return script(for: bundleID, tty: client.tty)
    }

    /// The jump to a cmux session: its tab, then its app. cmux's socket is the only thing that
    /// can select the tab, and the selection has to happen before the window comes forward or
    /// the user watches the wrong tab appear and then swap: so its answer is waited for. An
    /// error, no answer in time and no cmux to ask end alike: the app comes forward and the tab
    /// is wherever it is. Without a request the app comes forward at once. `activate` hears
    /// whether the tab was selected, for the row's line. Returns what `activate` did.
    @MainActor
    static func bringCmuxForward<Answer>(
        _ request: CmuxRequest?,
        ask: @MainActor (CmuxRequest) async -> Bool,
        activate: @MainActor (_ tabSelected: Bool) async -> Answer
    ) async -> Answer {
        var tabSelected = false
        if let request { tabSelected = await ask(request) }
        return await activate(tabSelected)
    }

    /// Bring the host app to the front: its own process when the pid is still valid,
    /// otherwise whichever running app carries that bundle id. Deliberately not
    /// `NSWorkspace.openApplication`, which would *launch* a terminal that has since
    /// quit — starting an empty cmux is not a jump to a session. nil when no such app runs.
    @MainActor
    private static func activate(pid: Int32?, bundleID: String?) async -> Brought? {
        if let pid, let app = NSRunningApplication(processIdentifier: pid) {
            return await bringForward(app)
        }
        guard let bundleID,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        else { return nil }
        return await bringForward(app)
    }

    /// `app` to the front by `bringForward(activate:activateSelf:selfIsActive:wait:)`: the app it
    /// asked to come forward, or a refusal when the activation could not be handed on.
    @MainActor
    private static func bringForward(_ app: NSRunningApplication) async -> Brought {
        let asked = await bringForward(
            activate: { app.activate(from: .current, options: [.activateAllWindows]) },
            activateSelf: { NSApp.activate() },
            selfIsActive: { NSApp.isActive },
            wait: { try? await Task.sleep(for: .seconds($0)) }
        )
        guard asked else { return .refused }
        return .asked(AgentHostInfo(pid: app.processIdentifier, bundleID: app.bundleIdentifier, tty: nil))
    }

    /// The activation from the island (notch-island spec 2026-10-29 § 3.5): Omelette hands its own
    /// activation on (`activate(from: .current)`). From a panel that never made Omelette active
    /// there may be none to hand on and AppKit says no; then Omelette activates itself — which
    /// AppKit completes later — and hands it on once more only once it is active, looking every
    /// `selfActivationChecks` step (Codex review 1). Never active: no second hand-over, false.
    @MainActor
    static func bringForward(
        activate: @MainActor () -> Bool,
        activateSelf: @MainActor () -> Void,
        selfIsActive: @MainActor () -> Bool,
        wait: @MainActor (TimeInterval) async -> Void
    ) async -> Bool {
        if activate() { return true }
        activateSelf()
        for delay in selfActivationChecks {
            if selfIsActive() { break }
            await wait(delay)
        }
        guard selfIsActive() else { return false }
        return activate()
    }

    /// The jump landed: after one of `landingChecks`' waits the app in front is `target` — by pid
    /// when it has one, else by bundle id (`PresenceMonitor.matches`).
    @MainActor
    static func confirmLanding(
        on target: AgentHostInfo,
        frontmost: @MainActor () -> PresenceMonitor.Frontmost?,
        wait: @MainActor (TimeInterval) async -> Void
    ) async -> Bool {
        for delay in landingChecks {
            await wait(delay)
            if PresenceMonitor.matches(frontmost: frontmost(), host: target) { return true }
        }
        return false
    }

    /// AppleScript that selects the tab/session whose tty matches, for the two
    /// terminals that expose a tty over Apple Events. nil for everything else —
    /// Ghostty, Warp, kitty, WezTerm, VS Code and Cursor have no such API, so
    /// activating the app is the whole jump there.
    ///
    /// `tell application id` addresses the app by bundle id: no guessing whether
    /// the user's copy is called "iTerm" or "iTerm2". `with timeout of 2 seconds`
    /// is what keeps a busy terminal from freezing our main thread — the default
    /// Apple Event timeout is two minutes.
    static func script(for bundleID: String, tty: String) -> String? {
        let tty = escapeForAppleScript(tty)
        switch bundleID {
        case terminalBundleID:
            return """
            with timeout of 2 seconds
                tell application id "com.apple.Terminal"
                    repeat with w in windows
                        repeat with t in tabs of w
                            if tty of t is "\(tty)" then
                                set frontmost of w to true
                                set selected of t to true
                                return
                            end if
                        end repeat
                    end repeat
                end tell
            end timeout
            """
        case iTermBundleID:
            return """
            with timeout of 2 seconds
                tell application id "com.googlecode.iterm2"
                    repeat with w in windows
                        repeat with t in tabs of w
                            repeat with s in sessions of t
                                if tty of s is "\(tty)" then
                                    select w
                                    select t
                                    select s
                                    return
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
            end timeout
            """
        default:
            return nil
        }
    }

    /// An AppleScript string literal only needs these two characters escaped.
    private static func escapeForAppleScript(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// NSAppleScript is documented as main-thread-only and the popover click that
    /// gets us here is already on the main actor. Errors are swallowed on purpose:
    /// denied automation (-1743), an app that quit (-600) and a tab that closed
    /// between the hook event and the click all mean the same thing to the user —
    /// the app is frontmost, the tab is wherever it is.
    @MainActor
    private static func run(_ source: String) {
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
    }
}
