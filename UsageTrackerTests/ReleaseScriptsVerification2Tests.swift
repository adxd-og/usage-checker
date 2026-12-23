import XCTest
@testable import Omelette

/// Spec 2026-12-23-backlog-closure § P6 and the ruled fix round that followed it, what the other
/// release script tests leave open: a checkout where the archive itself fetches the packages, the
/// DSA script that has the signing tool's name, the order of the two package folders, links into a
/// folder that is there, many links with odd names, an app that lies below `/Users/`, and a
/// packages root that is itself named `Users`. The scripts run as copies in a temp directory with
/// stand-ins first on PATH: nothing is built, signed, imaged or sent, and nothing is written
/// outside that directory.
final class ReleaseScriptsVerification2Tests: XCTestCase {
    private var directory: URL!

    private var temporary: URL { directory.appendingPathComponent("tmp", isDirectory: true) }

    override func setUpWithError() throws {
        let fileManager = FileManager.default
        let repo = try Self.repoRoot()
        directory = fileManager.temporaryDirectory
            .appendingPathComponent("ReleaseScriptsVerification2Tests \(UUID().uuidString)", isDirectory: true)
        for folder in ["scripts", "bin", "build", "tmp", "docs"] {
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
        try standIn("xcodegen", "echo call >> xcodegen.calls")
        try standIn("codesign", "echo CDHash=0123456789abcdef")
        try standIn("hdiutil", "for last; do :; done; echo image > \"$last\"")
        // An export makes a clean app. An archive runs `fetch.sh`, when a test left one, with the
        // packages folder it was given: what a build fetches is there only after it.
        try standIn("xcodebuild", #"""
        echo "$*" >> xcodebuild.calls
        while [ $# -gt 0 ]; do
          case "$1" in
            -clonedSourcePackagesDirPath) packages="$2"; echo "$2" > packages.path ;;
            -exportPath)
              mkdir -p "$2/Brioche.app/Contents/MacOS"
              echo clean > "$2/Brioche.app/Contents/MacOS/Omelette"
              ;;
            archive) [ ! -f fetch.sh ] || . ./fetch.sh ;;
          esac
          shift
        done
        """#)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - The signing tool

    /// The finding the kept tool answers: a checkout where nothing but `build_dmg.sh` has run has
    /// no packages folder under `build/`, and the tool arrives with the archive step.
    func testOnACheckoutWithoutPackagesTheToolTheArchiveFetchedSignsTheFeedAfterwards() throws {
        try write(#"""
        bin="$packages/artifacts/sparkle/Sparkle/bin"
        mkdir -p "$bin"
        printf '#!/bin/sh\necho '\''sparkle:edSignature="FETCHED==" length="3"'\''\n' > "$bin/sign_update"
        chmod 755 "$bin/sign_update"
        """#, to: "fetch.sh")
        try feed()

        let build = try runScript("build_dmg.sh")
        XCTAssertEqual(build.status, 0, build.output)
        for folder in ["build/DerivedData", "build/DerivedData-release"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(folder).path), folder)
        }
        let packages = try XCTUnwrap(written("packages.path"), build.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: packages), "the packages folder is gone")

        let appcast = try runScript("update_appcast.sh", "9.9.9", "99")

        XCTAssertEqual(appcast.status, 0, appcast.output)
        XCTAssertEqual(written("docs/appcast.xml")?.contains("sparkle:edSignature=\"FETCHED==\""), true, appcast.output)
    }

    /// Sparkle ships a second `sign_update`, a script for DSA keys, in `old_dsa_scripts`. With
    /// only that one there is no tool: none is kept, and the feed is not signed with it.
    func testTheDSAScriptOfTheSameNameIsNeverTakenForTheSigningTool() throws {
        try signingTool(
            at: "build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/old_dsa_scripts/sign_update",
            signature: "DSA=="
        )
        try feed()

        let build = try runScript("build_dmg.sh")
        XCTAssertEqual(build.status, 0, build.output)
        XCTAssertNil(written("build/release-tools/sign_update"), build.output)

        let appcast = try runScript("update_appcast.sh", "9.9.9", "99")

        XCTAssertEqual(appcast.status, 1, appcast.output)
        XCTAssertTrue(appcast.output.contains("sign_update not found"), appcast.output)
        XCTAssertEqual(written("docs/appcast.xml")?.contains("edSignature"), false, "the feed is not written")
    }

    /// With no kept tool the two package folders are asked as before: the release build's first.
    func testAToolInTheReleaseBuildsPackagesSignsBeforeOneInTheDebugBuilds() throws {
        try signingTool(at: "build/DerivedData/SourcePackages/artifacts/sparkle/bin/sign_update", signature: "DEBUG==")
        try signingTool(at: "build/DerivedData-release/SourcePackages/artifacts/sparkle/bin/sign_update", signature: "RELEASE==")
        try feed()

        let run = try runScript("update_appcast.sh", "9.9.9", "99")

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("docs/appcast.xml")?.contains("sparkle:edSignature=\"RELEASE==\""), true, run.output)
    }

    // MARK: - Links

    /// A link whose target is there is refused as a dangling one is, whether it spells the way in
    /// full or climbs there with `..`.
    func testALinkIntoAFolderThatIsThereIsRefusedWhicheverWayItSpellsThePath() throws {
        try write("source", to: "Users/someone/project/Source.swift")
        let app = try fakeApp(at: "build/export/Brioche.app", ["Contents/MacOS/Omelette": "clean", "Contents/Resources/a": "a"])
        let absolute = "\(app.path)/Contents/Resources/absolute"
        let climbing = "\(app.path)/Contents/Resources/climbing"
        try link(absolute, to: directory.appendingPathComponent("Users/someone/project/Source.swift").path)
        try link(climbing, to: "../../../../../Users/someone/project")
        XCTAssertTrue(FileManager.default.fileExists(atPath: absolute), "the target is there")
        XCTAssertTrue(FileManager.default.fileExists(atPath: climbing), "the target is there")

        let run = try makeImage(of: app.path)

        XCTAssertEqual(run.status, 1, run.output)
        XCTAssertTrue(run.output.contains("\(absolute)\n"), run.output)
        XCTAssertTrue(run.output.contains("\(climbing)\n"), run.output)
        XCTAssertTrue(run.output.contains("hold an absolute /Users/ path"), run.output)
        XCTAssertNil(written("build/Brioche.dmg"))
    }

    /// Each link that points there is named, at any depth and whatever it is called; the others
    /// are not.
    func testEveryLinkThatPointsBelowUsersIsNamedAmongManyThatDoNot() throws {
        let app = try fakeApp(at: "build/export/Brioche.app", [
            "Contents/MacOS/Omelette": "clean",
            "Contents/PlugIns/Widget.appex/Contents/MacOS/Widget": "clean",
        ])
        for number in 0..<60 {
            try link("\(app.path)/Contents/clean \(number)", to: "MacOS/Omelette")
        }
        let bad = [
            "Contents/first",
            "Contents/.hidden",
            "Contents/with a space ",
            "Contents/two\nlines",
            "Contents/PlugIns/Widget.appex/Contents/deep",
        ]
        for (number, place) in bad.enumerated() {
            try link("\(app.path)/\(place)", to: "/Users/someone/gone \(number)")
        }

        let run = try makeImage(of: app.path)

        XCTAssertEqual(run.status, 1, run.output)
        for place in bad {
            XCTAssertTrue(run.output.contains("\(app.path)/\(place)\n"), "\(place) is named: \(run.output)")
        }
        XCTAssertFalse(run.output.contains("Contents/clean "), run.output)
        XCTAssertNil(written("build/Brioche.dmg"))
    }

    /// A name with a space at either end, or a line break, is read as it is; and it is the target
    /// that counts, not the link's own path.
    func testLinksWithOddNamesThatPointElsewhereDoNotRefuseTheImage() throws {
        let app = try fakeApp(at: "build/export/Brioche.app", [
            "Contents/MacOS/Omelette": "clean",
            "Contents/Users/someone/a": "clean",
        ])
        for place in [
            "Contents/ends with a space ",
            "Contents/ends with a tab\t",
            "Contents/two\nlines",
            "Contents/ends with a line break\n",
            "Contents/back\\slash",
            "Contents/Users/someone/own path",
        ] {
            try link("\(app.path)/\(place)", to: "elsewhere")
        }

        let run = try makeImage(of: app.path)

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("build/Brioche.dmg"), "image")
    }

    /// Wherever the app itself lies, its framework's relative links are judged by what they say,
    /// not by where they end up.
    func testAFrameworksRelativeLinksPassInAnAppThatLiesBelowUsers() throws {
        let framework = "Contents/Frameworks/Sparkle.framework"
        let app = try fakeApp(at: "Users/someone/project/build/export/Brioche.app", [
            "Contents/MacOS/Omelette": "clean",
            "\(framework)/Versions/B/Sparkle": "clean",
            "\(framework)/Versions/B/Resources/Info.plist": "<plist/>",
        ])
        try link("\(app.path)/\(framework)/Versions/Current", to: "B")
        try link("\(app.path)/\(framework)/Sparkle", to: "Versions/Current/Sparkle")
        try link("\(app.path)/\(framework)/Resources", to: "Versions/Current/Resources")

        let run = try makeImage(of: app.path)

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("build/Brioche.dmg"), "image")
    }

    // MARK: - The packages root

    /// The packages folder made in a folder named `Users` lies below `/Users/` as much as one
    /// made further down.
    func testARootThatIsItselfAFolderNamedUsersIsRefused() throws {
        let users = directory.appendingPathComponent("volume/Users")
        try FileManager.default.createDirectory(at: users, withIntermediateDirectories: true)

        for chosen in [users.path, users.path + "/"] {
            let run = try runScript("build_dmg.sh", environment: ["BRIOCHE_PACKAGES_ROOT": chosen])

            XCTAssertEqual(run.status, 1, run.output)
            XCTAssertTrue(run.output.contains("the packages folder would lie below /Users/: \(chosen)\n"), run.output)
            XCTAssertNil(written("xcodegen.calls"), chosen)
            XCTAssertNil(written("xcodebuild.calls"), chosen)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: users.path), [], chosen)
        }
    }

    // MARK: - Helpers

    private struct Run {
        let status: Int32
        let output: String
    }

    /// A script of the copy, with the stand-ins first on PATH, BRIOCHE_PACKAGES_ROOT and TMPDIR in
    /// the test's directory and nothing else of this process's environment. Stdout and stderr
    /// together.
    private func runScript(_ name: String, _ arguments: String..., environment: [String: String] = [:]) throws -> Run {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [directory.appendingPathComponent("scripts/\(name)").path] + arguments
        process.currentDirectoryURL = directory
        process.environment = [
            "PATH": directory.appendingPathComponent("bin").path + ":/usr/bin:/bin:/usr/sbin:/sbin",
            "BRIOCHE_PACKAGES_ROOT": temporary.path,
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

    private func makeImage(of app: String) throws -> Run {
        try runScript("make_dmg.sh", app, directory.appendingPathComponent("build/Brioche.dmg").path)
    }

    /// What `update_appcast.sh` reads besides the tool: one floor, one section, an empty feed and
    /// an image.
    private func feed() throws {
        try write("options:\n  macOS: \"26.0\"\n", to: "project.yml")
        try write("## [9.9.9]\n- A line\n", to: "CHANGELOG.md")
        try write("<channel>\n<language>en</language>\n</channel>\n", to: "docs/appcast.xml")
        try write("dmg", to: "build/Brioche.dmg")
    }

    private func standIn(_ tool: String, _ body: String) throws {
        try executable("#!/bin/sh\n" + body + "\n", at: "bin/\(tool)")
    }

    /// A stand-in for Sparkle's `sign_update` that answers with this signature.
    private func signingTool(at place: String, signature: String) throws {
        try executable("#!/bin/sh\necho 'sparkle:edSignature=\"\(signature)\" length=\"3\"'\n", at: place)
    }

    private func executable(_ text: String, at place: String) throws {
        try write(text, to: place)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: directory.appendingPathComponent(place).path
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

    /// A symbolic link at a full path, to a target that need not be there.
    private func link(_ path: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
    }

    /// The checkout this bundle was built in, found by walking up from the bundle.
    private static func repoRoot() throws -> URL {
        var candidate = Bundle(for: ReleaseScriptsVerification2Tests.self).bundleURL
        for _ in 0..<25 {
            candidate = candidate.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("scripts/make_dmg.sh").path) {
                return candidate
            }
        }
        XCTFail("scripts/make_dmg.sh not found above the test bundle")
        throw CheckoutMissing()
    }
}

private struct CheckoutMissing: Error {}
