import Foundation

/// Reads which Claude Code is installed (spec 2026-12-23 features 4.5 § F5). Two copies can be: the
/// command and the one in the desktop app. Both read the same `settings.json`, so the older one
/// decides which hooks go in it (`ClaudeHookAllowance`).
struct ClaudeVersionReader: Sendable {
    /// `claude` where it is usually put, and the newest copy the desktop app bundles. Neither starts
    /// a process.
    var inKnownPlaces: @Sendable () -> String?
    var bundled: @Sendable () -> String?
    /// `claude` as the login shell finds it. It starts that shell, once per launch, so it is asked
    /// only when no known place has the command and its copy could change the set: when there is no
    /// other copy, or the Claude app's allows more than the base set and an older one would lower it.
    var onLoginPATH: @Sendable () -> String?
    /// What `claude --version` prints, for a copy whose path does not say.
    var printed: @Sendable (String) async -> String?
    /// Written "~" where a copy's place is named.
    var home: String

    func allowance() async -> ClaudeHookAllowance {
        var copies: [ClaudeHookAllowance.Copy] = []
        if let app = bundled() {
            copies.append(ClaudeHookAllowance.Copy(place: "in the Claude app", version: await version(of: app)))
        }
        let commandCouldChangeTheSet = copies.isEmpty || ClaudeHookAllowance(copies: copies).tier > .base
        if let command = inKnownPlaces() ?? (commandCouldChangeTheSet ? onLoginPATH() : nil) {
            copies.insert(ClaudeHookAllowance.Copy(
                place: "at \(SettingsCopy.tildePath(command, home: home))", version: await version(of: command)
            ), at: 0)
        }
        return ClaudeHookAllowance(copies: copies)
    }

    private func version(of path: String) async -> ClaudeVersion? {
        if let version = Self.version(inPath: path) { return version }
        guard let text = await printed(path) else { return nil }
        return ClaudeVersion(text)
    }

    /// The version in the path once its links are resolved: `…/claude/versions/2.1.357` for
    /// Anthropic's installer, `…/claude-code/2.1.357/…` for the desktop app and Homebrew's cask.
    /// Another tool's `versions/20.11.1` is not one.
    static func version(inPath path: String) -> ClaudeVersion? {
        let parts = URL(fileURLWithPath: path).resolvingSymlinksInPath().pathComponents
        for index in parts.indices.dropFirst(2) {
            let isVersion = parts[index - 1] == "claude-code"
                || (parts[index - 1] == "versions" && parts[index - 2] == "claude")
            if isVersion, let version = ClaudeVersion(parts[index]) { return version }
        }
        return nil
    }

    /// Prints one line, needs no network and writes nothing. nil when it cannot start, fails or
    /// takes longer than ten seconds.
    static func printedVersion(of path: String, environment: [String: String]) async -> String? {
        let output = try? await AgyCommand.run(
            executable: path,
            arguments: ["--version"],
            environment: environment,
            directory: FileManager.default.temporaryDirectory,
            deadline: 10,
            killGrace: 1,
            outputLimit: 4_096
        )
        return output.flatMap { String(data: $0, encoding: .utf8) }
    }

    /// The copy's own folder comes first on its PATH: npm's needs the `node` beside it.
    static func environment(
        for path: String, base: [String: String], home: String, user: String
    ) -> [String: String] {
        ClaudeCLIEnvironment.renewal(
            base: base,
            loginPATH: [URL(fileURLWithPath: path).deletingLastPathComponent().path] + AgyCommand.homebrewFolders,
            home: home, user: user
        )
    }

    static let live = ClaudeVersionReader(
        inKnownPlaces: {
            ClaudeBinaryLocator.inKnownPlaces(
                environment: ProcessInfo.processInfo.environment, homeDirectory: NSHomeDirectory(),
                isExecutable: { FileManager.default.isExecutableFile(atPath: $0) }
            )
        },
        bundled: {
            ClaudeBinaryLocator.newestBundled(
                applicationSupport: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            )
        },
        onLoginPATH: { ClaudeBinaryLocator.onLoginShellPATH() },
        printed: { path in
            await ClaudeVersionReader.printedVersion(
                of: path,
                environment: ClaudeVersionReader.environment(
                    for: path, base: ProcessInfo.processInfo.environment, home: NSHomeDirectory(), user: NSUserName()
                )
            )
        },
        home: NSHomeDirectory()
    )
}

/// The set of hooks this Mac's Claude Code may get, for every button that writes them. Read at
/// launch and when the Settings window opens, never for a permission request.
@MainActor
final class ClaudeHookSupport: ObservableObject {
    static let shared = ClaudeHookSupport()

    /// The base set until the first answer: right for every version.
    @Published private(set) var allowed: ClaudeHookAllowance = .unknown

    private let read: @Sendable () async -> ClaudeHookAllowance
    private var reading: Task<ClaudeHookAllowance, Never>?

    init(read: @escaping @Sendable () async -> ClaudeHookAllowance = { await ClaudeVersionReader.live.allowance() }) {
        self.read = read
    }

    /// Off the main actor: the lookup reads folders and can wait for the login shell. A call while a
    /// read is out waits for that one's answer.
    func refresh() async {
        let task: Task<ClaudeHookAllowance, Never>
        if let reading {
            task = reading
        } else {
            let read = self.read
            task = Task.detached(priority: .utility) { await read() }
            reading = task
        }
        let answer = await task.value
        if reading == task { reading = nil }
        if allowed != answer { allowed = answer }
    }
}
