import XCTest
@testable import Omelette

/// `AgyCommand.run` (spec 2026-10-16-antigravity-argon § "Package 2", Design: a hard
/// deadline, the child stopped when it overstays, no shell; session rulings A3, A5, A6:
/// the stdout reader is closed at the deadline, signals go only to a running child,
/// stdout is capped at 1 MiB). The child is `/bin/sh` or a stub script in this test's own
/// folder, never agy. These tests run real processes in real time; every timing
/// assertion keeps at least five times the margin it needs.
final class AgyCommandRunTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgyCommandRunTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// `script` under `/bin/sh -c`, in this test's folder. A test that names no grace gets a
    /// minute, so inside its wait only the SIGTERM can end the child; with a short grace the
    /// SIGKILL would end it there too, and the test would pass with no SIGTERM at all.
    private func sh(_ script: String, deadline: TimeInterval = 10, killGrace: TimeInterval = 60) async throws -> Data {
        try await AgyCommand.run(
            executable: "/bin/sh",
            arguments: ["-c", script],
            environment: ["PATH": "/usr/bin:/bin"],
            directory: directory,
            deadline: deadline,
            killGrace: killGrace
        )
    }

    /// The pid a script wrote to `name` in this test's folder.
    private func pid(in name: String) throws -> pid_t {
        let text = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
        return try XCTUnwrap(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// Whether `pid` is gone (exited and reaped) within `seconds`.
    private func isGone(_ pid: pid_t, within seconds: TimeInterval) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if kill(pid, 0) == -1, errno == ESRCH { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        } while Date() < end
        return false
    }

    /// The text of `name` in this test's folder once a script has written it, nil if it
    /// has not within `seconds`.
    private func contents(of name: String, within seconds: TimeInterval) async -> String? {
        let url = directory.appendingPathComponent(name)
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if let text = try? String(contentsOf: url, encoding: .utf8), text.hasSuffix("\n") {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        } while Date() < end
        return nil
    }

    func testStdoutComesBackWhenTheChildExitsZero() async throws {
        let output = try await sh("printf 'agy says hi'")
        XCTAssertEqual(String(decoding: output, as: UTF8.self), "agy says hi")
    }

    func testALargeOutputComesBackWhole() async throws {
        // More than a pipe holds: stdout is drained while the child runs.
        let output = try await sh("/usr/bin/head -c 200000 /dev/zero")
        XCTAssertEqual(output.count, 200_000)
    }

    func testANonZeroExitIsItsStatus() async {
        do {
            _ = try await sh("exit 3")
            XCTFail("a failed run is no reading")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .exitStatus(3))
        }
    }

    func testAMissingExecutableIsALaunchFailure() async {
        do {
            _ = try await AgyCommand.run(
                executable: directory.appendingPathComponent("no-such-agy").path,
                arguments: [],
                environment: [:],
                directory: directory,
                deadline: 10,
                killGrace: 0.3
            )
            XCTFail("nothing to start is no reading")
        } catch {
            guard case .launchFailed? = error as? AgyUsageError else {
                return XCTFail("expected launchFailed, got \(error)")
            }
        }
    }

    func testTheDeadlineAnswersTheCallerAndTerminatesTheChild() async throws {
        let started = Date()
        do {
            _ = try await sh("echo $$ > child.pid; exec /bin/sleep 30", deadline: 2)
            XCTFail("a child that outlives the deadline is no reading")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 6, "the caller is answered at the deadline")
        // A child that started writes its pid as its first line: waited for, not read once.
        guard let text = await contents(of: "child.pid", within: 10), let child = pid_t(text) else {
            XCTFail("the stand-in never wrote its pid")
            return
        }
        let gone = await isGone(child, within: 3)
        XCTAssertTrue(gone, "SIGTERM at the deadline ends the child")
    }

    /// SIGTERM first, SIGKILL after the grace. The child marks the SIGTERM it got and runs on,
    /// so only the SIGKILL can end it inside the wait. It loops instead of an `exec`, which
    /// would leave a sleep and no trap. The shell runs its trap between two sleeps, 0.05 s, a
    /// sixth of the grace. After half a minute the loop ends by itself, so a run whose SIGKILL
    /// is missing leaves nothing behind.
    func testAChildThatIgnoresSIGTERMIsKilledAfterTheGrace() async throws {
        let script = """
        trap 'echo TERM > signal' TERM; echo $$ > child.pid
        i=0; while [ $i -lt 600 ]; do /bin/sleep 0.05; i=$((i + 1)); done
        """
        let started = Date()
        do {
            _ = try await sh(script, deadline: 2, killGrace: 0.3)
            XCTFail("a child that outlives the deadline is no reading")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 6, "the caller does not wait for the grace")
        // Its trap and its pid are its first lines: waited for, not read once.
        guard let text = await contents(of: "child.pid", within: 10), let child = pid_t(text) else {
            XCTFail("the stand-in never wrote its pid")
            return
        }
        let gone = await isGone(child, within: 3)
        XCTAssertTrue(gone, "SIGKILL follows when SIGTERM did not end it")
        let mark = await contents(of: "signal", within: 1)
        XCTAssertEqual(mark, "TERM", "SIGTERM came first, and the child outlived it")
    }

    func testAGrandchildHoldingStdoutDoesNotHoldTheCaller() async throws {
        // The shell exits at once; the sleep it leaves behind keeps stdout open.
        let started = Date()
        do {
            _ = try await sh("/bin/sleep 30 & echo $! > grandchild.pid; exit 0", deadline: 2)
            XCTFail("stdout still open at the deadline is no reading")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 6)
        if let text = await contents(of: "grandchild.pid", within: 5), let grandchild = pid_t(text) {
            _ = kill(grandchild, SIGKILL)
        }
    }

    /// At the deadline the reader lets go of stdout (ruling A3): a process still holding
    /// it finds nobody reading, and no reader is left blocked on it. The grandchild writes
    /// at 1.5 s, five times the deadline, with SIGPIPE ignored so the failed write is
    /// what it reports (the shell's own `printf` checks its write, in a subshell of its
    /// own so its unwritten byte stays there).
    func testTheDeadlineClosesTheStdoutReader() async throws {
        let script = """
        ( trap '' PIPE; /bin/sleep 1.5; if ( printf x ); then echo open > wrote; else echo closed > wrote; fi ) &
        exit 0
        """
        do {
            _ = try await sh(script, deadline: 0.3)
            XCTFail("stdout still open at the deadline is no reading")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .timedOut)
        }
        let wrote = await contents(of: "wrote", within: 10)
        XCTAssertEqual(wrote, "closed", "after the deadline nobody reads the child's stdout")
    }

    /// Ruling A6: at most 1 MiB of stdout is kept. Exactly the cap is a whole answer.
    func testOutputUpToTheCapComesBackWhole() async throws {
        let output = try await sh("/usr/bin/head -c 1048576 /dev/zero")
        XCTAssertEqual(output.count, 1_048_576)
    }

    func testOneByteOverTheCapIsNoReading() async {
        do {
            _ = try await sh("/usr/bin/head -c 1048577 /dev/zero")
            XCTFail("output over the cap is no reading")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .outputTooLarge)
        }
    }

    func testAChildThatKeepsWritingPastTheCapIsStopped() async throws {
        do {
            _ = try await sh("echo $$ > child.pid; exec /bin/cat /dev/zero")
            XCTFail("output over the cap is no reading")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .outputTooLarge, "answered at the cap, long before the deadline")
        }
        let child = try pid(in: "child.pid")
        let gone = await isGone(child, within: 3)
        XCTAssertTrue(gone, "the child is terminated at the cap")
    }

    func testTheDeadlineIsFortyFiveSecondsTheGraceFiveAndTheCapOneMiB() {
        XCTAssertEqual(AgyCommand.deadline, 45)
        XCTAssertEqual(AgyCommand.killGrace, 5)
        XCTAssertEqual(AgyCommand.outputLimit, 1_048_576)
    }

    // MARK: - fetch: which agy, with what

    /// A stub `agy` in `bin/` under this test's folder: `body` after a `#!/bin/sh` line.
    private func stubAgy(_ body: String) throws -> URL {
        let bin = directory.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let stub = bin.appendingPathComponent("agy")
        try ("#!/bin/sh\n" + body + "\n").write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        return stub
    }

    func testFetchRunsTheAgyItFindsWithTheUsageArgumentsAndAutoUpdateOff() async throws {
        let stub = try stubAgy(#"printf '%s|%s' "$*" "$AGY_CLI_DISABLE_AUTO_UPDATE""#)
        let output = try await AgyCommand.fetch(
            environment: ["PATH": stub.deletingLastPathComponent().path],
            homeDirectory: directory.path,
            keychainState: { .unlocked },
            directory: directory,
            logDirectory: directory
        )
        XCTAssertEqual(
            String(decoding: output, as: UTF8.self),
            "--log-file \(directory.path)/agy-usage.log -p /usage --output-format json|true"
        )
    }

    func testFetchWithNoAgyAnywhereIsNotInstalled() async {
        do {
            _ = try await AgyCommand.fetch(
                environment: ["PATH": directory.path],
                homeDirectory: directory.path,
                // Not this Mac's file system: an agy from Homebrew would be found and started.
                isExecutable: { _ in false },
                keychainState: { .unlocked },
                directory: directory
            )
            XCTFail("no agy is no reading")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .notInstalled)
        }
    }

    /// The same through a real link, into an application made up in this test's folder: nothing
    /// is started. Only this folder's files count, so no agy of this Mac is found instead.
    func testALinkIntoAnApplicationIsNeverStarted() async throws {
        let root = directory.path
        let launcher = directory.appendingPathComponent("Editor.app/Contents/Resources/app/bin/editor")
        let bin = directory.appendingPathComponent("bin", isDirectory: true)
        for folder in [launcher.deletingLastPathComponent(), bin] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try "#!/bin/sh\n: > '\(root)/started'\n".write(to: launcher, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.path)
        try FileManager.default.createSymbolicLink(at: bin.appendingPathComponent("agy"), withDestinationURL: launcher)
        do {
            _ = try await AgyCommand.fetch(
                environment: ["PATH": bin.path],
                homeDirectory: root,
                isExecutable: { $0.hasPrefix(root) && FileManager.default.isExecutableFile(atPath: $0) },
                keychainState: { .unlocked },
                directory: directory,
                logDirectory: directory
            )
            XCTFail("a link into an application is no agy")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .notInstalled)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/started"), "the launcher was never started")
    }

    /// agy reads its sign-in from the login keychain on every run, and a locked keychain
    /// answers with a password panel no background poll may raise (session ruling D3).
    func testALockedKeychainNeverStartsAgy() async throws {
        let stub = try stubAgy(#": > "$0.ran""#)
        do {
            _ = try await AgyCommand.fetch(
                environment: ["PATH": stub.deletingLastPathComponent().path],
                homeDirectory: directory.path,
                keychainState: { .locked },
                directory: directory
            )
            XCTFail("a locked keychain is no reading")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .keychainLocked)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: stub.path + ".ran"), "agy was never started")
    }

    /// Ruling A8: only a keychain confirmed unlocked starts agy. A lock state that could
    /// not be read may be a locked keychain.
    func testAnUnknownKeychainStateNeverStartsAgy() async throws {
        let stub = try stubAgy(#": > "$0.ran""#)
        do {
            _ = try await AgyCommand.fetch(
                environment: ["PATH": stub.deletingLastPathComponent().path],
                homeDirectory: directory.path,
                keychainState: { .unknown },
                directory: directory
            )
            XCTFail("an unknown keychain state is no reading")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .keychainStateUnknown)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: stub.path + ".ran"), "agy was never started")
    }

    /// Ruling A7: agy sees HOME, USER, LOGNAME, TMPDIR, LANG, a fixed PATH and the
    /// auto-update switch, nothing else of Omelette's environment. The stub prints the
    /// environment it got; `PWD` and `SHLVL` are what `/bin/sh` itself adds.
    func testTheChildGetsOnlyTheAllowlistedEnvironment() async throws {
        let stub = try stubAgy("exec /usr/bin/env")
        let bin = stub.deletingLastPathComponent().path
        let output = try await AgyCommand.fetch(
            environment: [
                "HOME": directory.path,
                "USER": "omelette",
                "LOGNAME": "omelette",
                "TMPDIR": directory.path + "/",
                "LANG": "en_US.UTF-8",
                "PATH": "/opt/homebrew/bin:/usr/local/bin",
                "AGY_BIN": stub.path,
                "OMELETTE_TEST_SECRET": "do-not-pass-this-on",
                "SSH_AUTH_SOCK": "/private/tmp/agent.sock",
            ],
            homeDirectory: directory.path,
            keychainState: { .unlocked },
            directory: directory,
            logDirectory: directory
        )
        var seen: [String: String] = [:]
        for line in String(decoding: output, as: UTF8.self).split(separator: "\n") {
            let pair = line.split(separator: "=", maxSplits: 1).map(String.init)
            seen[pair[0]] = pair.count > 1 ? pair[1] : ""
        }
        for added in ["PWD", "SHLVL", "_"] { seen[added] = nil }
        XCTAssertEqual(seen, [
            "HOME": directory.path,
            "USER": "omelette",
            "LOGNAME": "omelette",
            "TMPDIR": directory.path + "/",
            "LANG": "en_US.UTF-8",
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:" + bin,
            "AGY_CLI_DISABLE_AUTO_UPDATE": "true",
        ])
    }

    func testTheEnvironmentRuleKeepsWhatIsSetAndFallsBackForHome() {
        let agy = "/home/omelette/.local/bin/agy"
        XCTAssertEqual(
            AgyCommand.childEnvironment(
                from: ["USER": "omelette", "LANG": "", "TERM": "xterm", "PATH": "/opt/bin", "AWS_SECRET_ACCESS_KEY": "x"],
                executable: agy,
                homeDirectory: "/home/omelette"
            ),
            [
                "HOME": "/home/omelette",
                "USER": "omelette",
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/home/omelette/.local/bin",
                "AGY_CLI_DISABLE_AUTO_UPDATE": "true",
            ],
            "an empty LANG is not set; a missing HOME is the home folder"
        )
        XCTAssertEqual(
            AgyCommand.childEnvironment(from: ["HOME": "/home/omelette"], executable: "/usr/bin/agy", homeDirectory: "/home/omelette")["PATH"],
            "/usr/bin:/bin:/usr/sbin:/sbin",
            "agy in a system folder adds nothing to PATH"
        )
    }
}
