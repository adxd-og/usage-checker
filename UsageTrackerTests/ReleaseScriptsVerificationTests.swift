import XCTest
@testable import Omelette

/// Spec 2026-12-23-backlog-closure § P6 (and amendments A3, A9), what `ReleaseScriptsTests` and
/// the appcast tests leave open: where in a bundle the search looks, what counts as a match, when
/// the upload refusal comes, the directory a script is started from, the packages folder with no
/// BRIOCHE_PACKAGES_ROOT, and the signing tool an earlier release build left. The scripts run as
/// copies in a temp directory with stand-ins first on PATH: nothing is built, signed, imaged or
/// sent, and nothing is written outside that directory.
final class ReleaseScriptsVerificationTests: XCTestCase {
    private var directory: URL!

    private var image: URL { directory.appendingPathComponent("build/Brioche.dmg") }

    override func setUpWithError() throws {
        let fileManager = FileManager.default
        let repo = try Self.repoRoot()
        directory = fileManager.temporaryDirectory
            .appendingPathComponent("ReleaseScriptsVerificationTests \(UUID().uuidString)", isDirectory: true)
        for folder in ["scripts", "bin", "build", "tmp", "elsewhere", "docs"] {
            try fileManager.createDirectory(at: directory.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for script in try fileManager.contentsOfDirectory(atPath: repo.appendingPathComponent("scripts").path)
        where script.hasSuffix(".sh") {
            try fileManager.copyItem(
                at: repo.appendingPathComponent("scripts/\(script)"),
                to: directory.appendingPathComponent("scripts/\(script)")
            )
        }
        try write("DEVELOPMENT_TEAM = TESTTEAM00\n", to: "signing.xcconfig")
        // The stand-ins name their logs by full path: a script may be started from anywhere.
        let calls = quoted("calls.log")
        try standIn("xcodegen", "echo xcodegen >> \(calls)")
        try standIn("codesign", "echo CDHash=0123456789abcdef")
        try standIn("spctl", "exit 0")
        try standIn("curl", "echo curl >> \(calls)")
        try standIn("xcrun", "echo xcrun >> \(calls); echo '  id: 00000000-0000-0000-0000-000000000000'")
        try standIn("hdiutil", "for last; do :; done; echo image > \"$last\"")
        try standIn("xcodebuild", """
        echo xcodebuild >> \(calls)
        while [ $# -gt 0 ]; do
          case "$1" in
            -clonedSourcePackagesDirPath) echo "$2" > \(quoted("packages.path")) ;;
            -exportPath)
              mkdir -p "$2/Brioche.app/Contents/MacOS"
              echo clean > "$2/Brioche.app/Contents/MacOS/Omelette"
              ;;
          esac
          shift
        done
        """)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - What the search covers

    /// "An app in which any file holds /Users/": the widget extension, the daemon's plist, a
    /// resource and a hidden file count as the executables do.
    func testAPathInAnyFileOfTheBundleRefusesTheImage() throws {
        let places = [
            "Contents/PlugIns/UsageTrackerWidget.appex/Contents/MacOS/UsageTrackerWidget",
            "Contents/Library/LaunchDaemons/com.usagetracker.app.keepawake.plist",
            "Contents/Resources/Pets/a pet.json",
            "Contents/Resources/.hidden",
        ]
        for (number, place) in places.enumerated() {
            let app = try fakeApp(at: "case \(number)/Brioche.app", [
                "Contents/MacOS/Omelette": "clean",
                place: "{\"source\": \"/Users/someone/project/file\"}",
            ])

            let run = try runScript("make_dmg.sh", app.path, image.path)

            XCTAssertEqual(run.status, 1, "\(place): \(run.output)")
            XCTAssertTrue(run.output.contains("\(app.path)/\(place)\n"), "\(place) is named: \(run.output)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: image.path), place)
        }
    }

    /// The rule is the string `/Users/`: what only resembles it is no reason to refuse.
    func testWhatOnlyResemblesTheStringDoesNotRefuseTheImage() throws {
        let app = try fakeApp(at: "Brioche.app", [
            "Contents/MacOS/Omelette": "Users/someone /Users /Usersmith /users/someone /USERS/someone",
        ])

        let run = try runScript("make_dmg.sh", app.path, image.path)

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("build/Brioche.dmg"), "image")
    }

    // MARK: - From any directory

    /// The image script asks the check beside itself, with the caller's relative paths.
    func testTheImageScriptWorksWhenStartedFromAnotherDirectory() throws {
        try fakeApp(at: "elsewhere/my app.app", ["Contents/MacOS/my app": "clean"])

        let run = try runScript("make_dmg.sh", "my app.app", "out dir/my image.dmg", from: "elsewhere")

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("elsewhere/out dir/my image.dmg"), "image")
    }

    /// A3: the refusal comes before the script reaches for the network at all, on either route.
    func testARefusedAppIsNeverTakenToTheNetwork() throws {
        try fakeApp(at: "build/UsageTracker.xcarchive/Products/Applications/Brioche.app", [
            "Contents/MacOS/Omelette": "clean",
        ])
        try fakeApp(at: "build/export/Brioche.app", ["Contents/MacOS/Omelette": "/Users/someone/x"])
        try write("image", to: "build/Brioche.dmg")

        for route in [[:], ["NOTARY_PROFILE": "test"]] {
            let run = try runScript("notarize_dmg.sh", environment: route, from: "elsewhere")

            XCTAssertEqual(run.status, 1, run.output)
            XCTAssertTrue(run.output.contains("build/export/Brioche.app/Contents/MacOS/Omelette\n"), run.output)
            XCTAssertNil(written("calls.log"), "no curl, xcrun or xcodebuild: \(run.output)")
        }
    }

    // MARK: - The packages folder

    /// With no BRIOCHE_PACKAGES_ROOT, or an empty one, the folder is asked for under /private/tmp,
    /// also when TMPDIR points elsewhere, as it does in every run here. The `mktemp` stand-in
    /// keeps what it was asked and makes the folder inside the test's own.
    func testWithoutAChosenRootThePackagesFolderIsMadeUnderPrivateTmpWhateverTMPDIRIs() throws {
        try standIn("mktemp", "echo \"$@\" > \(quoted("mktemp.asked")); mkdir \(quoted("made")) && echo \(quoted("made"))")

        for environment in [[:], ["BRIOCHE_PACKAGES_ROOT": ""]] {
            let run = try runScript("build_dmg.sh", environment: environment, packagesRoot: false)

            XCTAssertEqual(run.status, 0, run.output)
            let asked = try XCTUnwrap(written("mktemp.asked"), run.output)
            XCTAssertTrue(asked.hasPrefix("-d /private/tmp/"), asked)
            XCTAssertEqual(written("packages.path"), directory.appendingPathComponent("made").path)
        }
    }

    // MARK: - The signing tool

    /// A Mac that released before this change may hold Sparkle's `sign_update` only in the
    /// release build's folder: the feed is still written from there.
    func testTheToolAnEarlierReleaseBuildLeftStillSignsWithoutADebugBuild() throws {
        let tool = "build/DerivedData-release/SourcePackages/artifacts/sparkle/bin/sign_update"
        try write("#!/bin/sh\necho 'sparkle:edSignature=\"FIXTURE==\" length=\"3\"'\n", to: tool)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: directory.appendingPathComponent(tool).path
        )
        try write("options:\n  macOS: \"26.0\"\n", to: "project.yml")
        try write("## [9.9.9]\n- A line\n", to: "CHANGELOG.md")
        try write("<channel>\n<language>en</language>\n</channel>\n", to: "docs/appcast.xml")
        try write("dmg", to: "build/Brioche.dmg")

        let run = try runScript("update_appcast.sh", "9.9.9", "99")

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("docs/appcast.xml")?.contains("sparkle:edSignature=\"FIXTURE==\""), true, run.output)
    }

    // MARK: - Helpers

    private struct Run {
        let status: Int32
        let output: String
    }

    /// A script of the copy, with the stand-ins first on PATH and nothing else of this process's
    /// environment. TMPDIR is inside the test's directory; `packagesRoot` puts
    /// BRIOCHE_PACKAGES_ROOT there too. Stdout and stderr together.
    private func runScript(
        _ name: String,
        _ arguments: String...,
        environment: [String: String] = [:],
        packagesRoot: Bool = true,
        from folder: String? = nil
    ) throws -> Run {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [directory.appendingPathComponent("scripts/\(name)").path] + arguments
        process.currentDirectoryURL = folder.map { directory.appendingPathComponent($0) } ?? directory
        let temporary = directory.appendingPathComponent("tmp").path
        var variables = [
            "PATH": directory.appendingPathComponent("bin").path + ":/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": temporary,
        ]
        if packagesRoot { variables["BRIOCHE_PACKAGES_ROOT"] = temporary }
        process.environment = variables.merging(environment) { _, given in given }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        // Drained before waiting: a `waitUntilExit` before a read is the classic pipe deadlock.
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    /// A full path in the test's directory, quoted for a stand-in.
    private func quoted(_ name: String) -> String {
        "'\(directory.appendingPathComponent(name).path)'"
    }

    private func standIn(_ tool: String, _ body: String) throws {
        try write("#!/bin/sh\n" + body + "\n", to: "bin/\(tool)")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: directory.appendingPathComponent("bin/\(tool)").path
        )
    }

    private func write(_ text: String, to name: String) throws {
        let url = directory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func written(_ name: String) -> String? {
        try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// An app at `place` with one file per entry: path inside the app, contents.
    @discardableResult
    private func fakeApp(at place: String, _ files: [String: String]) throws -> URL {
        for (path, contents) in files {
            try write(contents, to: "\(place)/\(path)")
        }
        return directory.appendingPathComponent(place)
    }

    /// The checkout this bundle was built in, found by walking up from the bundle.
    private static func repoRoot() throws -> URL {
        var candidate = Bundle(for: ReleaseScriptsVerificationTests.self).bundleURL
        for _ in 0..<25 {
            candidate = candidate.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("scripts/make_dmg.sh").path) {
                return candidate
            }
        }
        XCTFail("scripts/make_dmg.sh not found above the test bundle")
        throw CheckoutNotFound()
    }
}

private struct CheckoutNotFound: Error {}
