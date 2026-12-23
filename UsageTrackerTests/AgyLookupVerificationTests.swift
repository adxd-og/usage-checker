import XCTest
@testable import Omelette

/// Verifier tests for what is and is not `agy` (spec 2026-12-23-backlog-closure § P7, "What is
/// not `agy`" and "Where `agy` is looked for"; plan amendments A7 and A8). The links are real
/// links in this test's folder, read by the lookup's own resolver; `isExecutable` answers for
/// that folder only, so nothing of this Mac's is read or started.
final class AgyLookupVerificationTests: XCTestCase {
    private var root: String!
    private let launcher = "Editor.app/Contents/Resources/app/bin/editor"

    override func setUpWithError() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgyLookupVerificationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        root = directory.path
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: root)
    }

    /// A script at `path` under the test's folder that leaves a mark when something runs it.
    private func program(_ path: String) throws {
        let file = root + "/" + path
        try makeFolder(of: file)
        try "#!/bin/sh\n: > '\(root!)/started'\n".write(toFile: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file)
    }

    /// A link at `path`; `target` is written into the link as given, absolute or relative.
    private func link(_ path: String, to target: String) throws {
        let file = root + "/" + path
        try makeFolder(of: file)
        try FileManager.default.createSymbolicLink(atPath: file, withDestinationPath: target)
    }

    private func makeFolder(of file: String) throws {
        try FileManager.default.createDirectory(
            atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true
        )
    }

    private func isExecutableHere(_ path: String) -> Bool {
        path.hasPrefix(root) && FileManager.default.isExecutableFile(atPath: path)
    }

    private func found(_ environment: [String: String]) -> String? {
        AgyCommand.executablePath(
            environment: environment, homeDirectory: root + "/home", isExecutable: isExecutableHere
        )
    }

    /// Directly is the builder's case. A link may also lead there through other links, be
    /// written relative, sit under `~/.local/bin`, answer to a bare `AGY_BIN` name, or be a
    /// folder of the PATH that is itself a link into the application.
    func testAChainARelativeLinkAndALinkedFolderIntoAnApplicationAreNeverStarted() async throws {
        try program(launcher)
        try program("Editor.app/Contents/Resources/app/bin/agy")
        try link("chain/agy", to: root + "/chain/second")
        try link("chain/second", to: root + "/chain/third")
        try link("chain/third", to: root + "/" + launcher)
        try link("relative/agy", to: "../" + launcher)
        try link("home/.local/bin/agy", to: "../../../" + launcher)
        try link("linked-folder", to: root + "/Editor.app/Contents/Resources/app/bin")
        try link("bare/agy-beta", to: "../" + launcher)
        let inPATH = ["chain", "relative", "linked-folder"].map { root + "/" + $0 }
        for candidate in inPATH.map({ $0 + "/agy" }) + [root + "/home/.local/bin/agy", root + "/bare/agy-beta"] {
            XCTAssertTrue(isExecutableHere(candidate), "the link works, so only the rule can skip it: \(candidate)")
        }

        for folder in inPATH {
            XCTAssertNil(found(["PATH": folder]), folder)
        }
        XCTAssertNil(found(["AGY_BIN": "agy-beta", "PATH": root + "/bare"]))

        let environment = ["PATH": inPATH.joined(separator: ":")]
        do {
            _ = try await AgyCommand.fetch(
                environment: environment, homeDirectory: root + "/home", isExecutable: isExecutableHere,
                keychainState: { .unlocked }, directory: URL(fileURLWithPath: root),
                logDirectory: URL(fileURLWithPath: root + "/logs")
            )
            XCTFail("every candidate leads into an application")
        } catch {
            XCTAssertEqual(error as? AgyUsageError, .notInstalled)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/started"), "nothing was started")

        try program("cli/agy")
        XCTAssertEqual(
            found(["PATH": environment["PATH"]! + ":" + root + "/cli"]), root + "/cli/agy",
            "the search goes on past them"
        )
    }

    /// Only a bundle counts: a folder whose name merely starts like one does not.
    func testAnAgyInAFolderOnlyNamedLikeABundleIsNotSkipped() throws {
        try program("Editor.app-old/Contents/MacOS/agy")
        try program("Editor.apps/Contents/agy")
        try link("bin/agy", to: root + "/Editor.app-old/Contents/MacOS/agy")

        for folder in ["Editor.app-old/Contents/MacOS", "Editor.apps/Contents", "bin"] {
            XCTAssertEqual(found(["PATH": root + "/" + folder]), root + "/" + folder + "/agy", folder)
        }
    }

    /// A bare name is looked up in the PATH and Homebrew's folders only: the installer's
    /// folder is not asked even for a file of that very name.
    func testABareAGYBINNameIsNotLookedUpInTheLocalBin() {
        var asked: [String] = []
        let found = AgyCommand.executablePath(
            environment: ["AGY_BIN": "agy-beta", "PATH": "/opt/tools/bin"], homeDirectory: "/home/omelette",
            isExecutable: {
                asked.append($0)
                return $0 == "/home/omelette/.local/bin/agy-beta"
            },
            resolvingLinks: { $0 }
        )
        XCTAssertNil(found)
        XCTAssertEqual(asked, ["/opt/tools/bin/agy-beta", "/opt/homebrew/bin/agy-beta", "/usr/local/bin/agy-beta"])
    }

    /// A blank `AGY_BIN` is none. Spaces around a path are not part of it, spaces inside are.
    func testABlankAGYBINIsUnsetAndOnlyTheSpacesAroundAPathAreDropped() {
        func found(_ bin: String, executable: String) -> String? {
            AgyCommand.executablePath(
                environment: ["AGY_BIN": bin], homeDirectory: "/home/omelette",
                isExecutable: { $0 == executable }, resolvingLinks: { $0 }
            )
        }
        let local = "/home/omelette/.local/bin/agy"
        XCTAssertEqual(found("", executable: local), local)
        XCTAssertEqual(found(" \n", executable: local), local)
        XCTAssertEqual(found("  /opt/my tools/agy \n", executable: "/opt/my tools/agy"), "/opt/my tools/agy")
    }
}
