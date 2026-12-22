import XCTest
@testable import Omelette

/// The scripts that make a release image (spec 2026-12-23-backlog-closure § P6). Each test
/// copies the real scripts into a temp directory of its own and runs them with stand-ins for
/// `xcodegen`, `xcodebuild`, `codesign` and `hdiutil` first on PATH and with TMPDIR inside that
/// directory: nothing is built, signed or imaged, the checkout's `build/` is never touched, and
/// nothing is written anywhere else. The directory's name holds a space, as a checkout's may.
final class ReleaseScriptsTests: XCTestCase {
    private var directory: URL!

    /// Where the scripts of a test make their temporary folders.
    private var temporary: URL { directory.appendingPathComponent("tmp", isDirectory: true) }

    /// Leaves in the working directory (the scripts' root) what a test asks about: a line per
    /// call, the packages folder it was given, whether that folder was there and empty, and a
    /// copy of it as it was then (`packages.seen`). It writes into the folder, as a checkout
    /// does. An export makes a clean app. The archive fails when the test left `archive.fails`.
    private static let xcodebuild = #"""
    echo "$*" >> xcodebuild.calls
    while [ $# -gt 0 ]; do
      case "$1" in
        -clonedSourcePackagesDirPath)
          echo "$2" > packages.path
          [ -d "$2" ] && [ -z "$(ls -A "$2")" ] && echo yes > packages.fresh
          cp -R "$2" packages.seen
          mkdir -p "$2/checkouts/CodexBar"
          echo archive > "$2/checkouts/CodexBar/Package.swift"
          ;;
        -exportPath)
          mkdir -p "$2/Brioche.app/Contents/MacOS"
          echo clean > "$2/Brioche.app/Contents/MacOS/Omelette"
          ;;
        archive)
          [ ! -f archive.fails ] || exit 65
          ;;
      esac
      shift
    done
    """#

    override func setUpWithError() throws {
        let fileManager = FileManager.default
        let repo = try Self.repoRoot()
        directory = fileManager.temporaryDirectory
            .appendingPathComponent("ReleaseScriptsTests \(UUID().uuidString)", isDirectory: true)
        for folder in ["scripts", "bin", "build", "tmp"] {
            try fileManager.createDirectory(at: directory.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for script in ["scripts/build_dmg.sh", "scripts/make_dmg.sh"] {
            try fileManager.copyItem(at: repo.appendingPathComponent(script), to: directory.appendingPathComponent(script))
        }
        try "DEVELOPMENT_TEAM = TESTTEAM00\n"
            .write(to: directory.appendingPathComponent("signing.xcconfig"), atomically: true, encoding: .utf8)
        try standIn("xcodegen", "echo call >> xcodegen.calls")
        try standIn("codesign", "exit 0")
        try standIn("hdiutil", "for last; do :; done; echo image > \"$last\"")
        try standIn("xcodebuild", Self.xcodebuild)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - build_dmg.sh: where the packages are checked out

    /// The packages of a release build are checked out in a folder made for that build.
    func testTheArchiveChecksItsPackagesOutInAFreshFolderThatIsGoneAfterwards() throws {
        let run = try runScript("build_dmg.sh")

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("build/Brioche.dmg"), "image")
        let packages = try XCTUnwrap(written("packages.path"), "the archive is given a packages folder")
        XCTAssertTrue(packages.hasPrefix(temporary.path + "/brioche-packages."), packages)
        XCTAssertEqual(written("packages.fresh"), "yes", "the folder is there and empty when xcodebuild starts")
        XCTAssertFalse(FileManager.default.fileExists(atPath: packages), "it goes when the script ends")
    }

    func testAFailedArchiveLeavesNoPackagesFolderBehind() throws {
        try Data().write(to: directory.appendingPathComponent("archive.fails"))

        let run = try runScript("build_dmg.sh")

        XCTAssertEqual(run.status, 65, run.output)
        let packages = try XCTUnwrap(written("packages.path"), "the archive is given a packages folder")
        XCTAssertFalse(FileManager.default.fileExists(atPath: packages), "it goes on an early exit too")
        XCTAssertNil(written("build/Brioche.dmg"))
    }

    /// With no folder to check out in, the script stops; it does not go on without one.
    func testWithoutAPackagesFolderNothingIsArchived() throws {
        try standIn("mktemp", "echo 'mktemp: no folder' >&2; exit 1")

        let run = try runScript("build_dmg.sh")

        XCTAssertNotEqual(run.status, 0, run.output)
        XCTAssertNil(written("xcodebuild.calls"), "xcodebuild is never started")
    }

    /// A TMPDIR below `/Users/` is refused, named directly or through a link.
    func testATemporaryFolderBelowUsersStopsTheScriptBeforeAnythingIsBuilt() throws {
        let below = directory.appendingPathComponent("Users/someone/tmp")
        try FileManager.default.createDirectory(at: below, withIntermediateDirectories: true)
        let link = directory.appendingPathComponent("elsewhere")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: below)

        for chosen in [below.path, link.path] {
            let run = try runScript("build_dmg.sh", environment: ["TMPDIR": chosen])

            XCTAssertEqual(run.status, 1, run.output)
            XCTAssertTrue(run.output.contains("the temporary folder lies below /Users/: \(chosen)\n"), run.output)
            XCTAssertNil(written("xcodegen.calls"), chosen)
            XCTAssertNil(written("xcodebuild.calls"), chosen)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: below.path), [], chosen)
        }
    }

    /// What an earlier build checked out is copied in, so it is not fetched again. The folder
    /// under `build/` is only read.
    func testTheArchiveStartsFromTheReleaseBuildsPackagesWhenTheyAreThere() throws {
        try packages(in: "build/DerivedData-release/SourcePackages", reading: "release")
        try packages(in: "build/DerivedData/SourcePackages", reading: "debug")

        let run = try runScript("build_dmg.sh")

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("packages.seen/checkouts/CodexBar/Package.swift"), "release")
        XCTAssertEqual(written("packages.seen/workspace-state.json"), "release")
        XCTAssertEqual(written("build/DerivedData-release/SourcePackages/checkouts/CodexBar/Package.swift"), "release")
    }

    func testTheArchiveStartsFromTheDebugBuildsPackagesOtherwise() throws {
        try packages(in: "build/DerivedData/SourcePackages", reading: "debug")

        let run = try runScript("build_dmg.sh")

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("packages.seen/checkouts/CodexBar/Package.swift"), "debug")
        XCTAssertEqual(written("packages.seen/workspace-state.json"), "debug")
        XCTAssertEqual(written("build/DerivedData/SourcePackages/checkouts/CodexBar/Package.swift"), "debug")
    }

    // MARK: - Helpers

    private struct Run {
        let status: Int32
        let output: String
    }

    /// A script of the copy, with the stand-ins first on PATH, TMPDIR in the test's directory and
    /// nothing else of this process's environment (an App Store Connect key in it would change
    /// what build_dmg.sh passes on); `environment` adds to that or replaces it. Stdout and stderr
    /// together.
    private func runScript(_ name: String, _ arguments: String..., environment: [String: String] = [:]) throws -> Run {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [directory.appendingPathComponent("scripts/\(name)").path] + arguments
        process.currentDirectoryURL = directory
        process.environment = [
            "PATH": directory.appendingPathComponent("bin").path + ":/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": temporary.path,
        ].merging(environment) { _, given in given }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        // Drained before waiting: a `waitUntilExit` before a read is the classic pipe deadlock.
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    /// Puts a shell script in the place of `tool` for the scripts under test.
    private func standIn(_ tool: String, _ body: String) throws {
        let url = directory.appendingPathComponent("bin/\(tool)")
        try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// The text of a file a script or a stand-in left in the directory; nil when there is none.
    private func written(_ name: String) -> String? {
        try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A folder shaped like xcodebuild's `SourcePackages`, each of its files holding `mark`.
    private func packages(in folder: String, reading mark: String) throws {
        let root = directory.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("checkouts/CodexBar"), withIntermediateDirectories: true)
        for file in ["workspace-state.json", "checkouts/CodexBar/Package.swift"] {
            try mark.write(to: root.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }
    }

    /// The checkout this bundle was built in, found by walking up from the bundle, as
    /// `UpdateAppcastScriptTests.repoRoot` does.
    private static func repoRoot() throws -> URL {
        var candidate = Bundle(for: ReleaseScriptsTests.self).bundleURL
        for _ in 0..<25 {
            candidate = candidate.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("scripts/make_dmg.sh").path) {
                return candidate
            }
        }
        XCTFail("scripts/make_dmg.sh not found above the test bundle")
        throw RepoRootNotFound()
    }
}

private struct RepoRootNotFound: Error {}
