import XCTest
@testable import Omelette

/// The scripts that make a release image (spec 2026-12-23-backlog-closure § P6). Each test
/// copies the real scripts into a temp directory of its own and runs them with stand-ins for
/// `xcodegen`, `xcodebuild`, `xcrun`, `codesign`, `spctl`, `curl` and `hdiutil` first on PATH and
/// with BRIOCHE_PACKAGES_ROOT and TMPDIR inside that directory: nothing is built, signed, imaged
/// or sent anywhere, the checkout's `build/` is never touched, and nothing is written anywhere
/// else. The directory's name holds a space, as a checkout's may.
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
        // All of them: they call each other.
        for script in try fileManager.contentsOfDirectory(atPath: repo.appendingPathComponent("scripts").path)
        where script.hasSuffix(".sh") {
            try fileManager.copyItem(
                at: repo.appendingPathComponent("scripts/\(script)"),
                to: directory.appendingPathComponent("scripts/\(script)")
            )
        }
        try "DEVELOPMENT_TEAM = TESTTEAM00\n"
            .write(to: directory.appendingPathComponent("signing.xcconfig"), atomically: true, encoding: .utf8)
        try standIn("xcodegen", "echo call >> xcodegen.calls")
        // One hash for every app, so a notarized app is the exported one to `notarize_dmg.sh`.
        try standIn("codesign", "echo CDHash=0123456789abcdef")
        try standIn("spctl", "exit 0")
        try standIn("curl", "exit 0")
        // A line per call; the id is what `notarytool submit` answers with.
        try standIn("xcrun", "echo \"$*\" >> xcrun.calls; echo '  id: 00000000-0000-0000-0000-000000000000'")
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
        XCTAssertTrue(packages.hasPrefix(try resolved(temporary) + "/brioche-packages."), packages)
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

    /// A chosen folder is resolved once: what was checked is what the archive gets, also when the
    /// folder is given as a link.
    func testTheArchiveIsGivenTheResolvedPathOfAChosenLink() throws {
        let link = directory.appendingPathComponent("elsewhere")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: temporary)

        let run = try runScript("build_dmg.sh", environment: ["BRIOCHE_PACKAGES_ROOT": link.path])

        XCTAssertEqual(run.status, 0, run.output)
        let packages = try XCTUnwrap(written("packages.path"), "the archive is given a packages folder")
        XCTAssertTrue(packages.hasPrefix(try resolved(temporary) + "/brioche-packages."), packages)
    }

    /// A chosen folder that is not there, is a file, or lets nobody in is named in one line.
    func testAPackagesRootThatCannotBeEnteredStopsTheScriptBeforeAnythingIsBuilt() throws {
        let missing = directory.appendingPathComponent("missing")
        let file = directory.appendingPathComponent("file")
        try Data().write(to: file)
        let locked = directory.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0])
        // tearDown cannot remove a folder nobody may enter.
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        for chosen in [missing.path, file.path, locked.path] {
            let run = try runScript("build_dmg.sh", environment: ["BRIOCHE_PACKAGES_ROOT": chosen])

            XCTAssertEqual(run.status, 1, run.output)
            XCTAssertEqual(run.output, "ERROR: cannot enter the folder BRIOCHE_PACKAGES_ROOT names: \(chosen)\n")
            XCTAssertNil(written("xcodegen.calls"), chosen)
            XCTAssertNil(written("xcodebuild.calls"), chosen)
        }
    }

    /// A BRIOCHE_PACKAGES_ROOT below `/Users/` is refused, named directly or through a link.
    func testAPackagesRootBelowUsersStopsTheScriptBeforeAnythingIsBuilt() throws {
        let below = directory.appendingPathComponent("Users/someone/tmp")
        try FileManager.default.createDirectory(at: below, withIntermediateDirectories: true)
        let link = directory.appendingPathComponent("elsewhere")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: below)

        for chosen in [below.path, link.path] {
            let run = try runScript("build_dmg.sh", environment: ["BRIOCHE_PACKAGES_ROOT": chosen])

            XCTAssertEqual(run.status, 1, run.output)
            XCTAssertTrue(run.output.contains("the packages folder would lie below /Users/: \(chosen)\n"), run.output)
            XCTAssertTrue(run.output.contains("Set BRIOCHE_PACKAGES_ROOT to a folder outside it"), run.output)
            XCTAssertNil(written("xcodegen.calls"), chosen)
            XCTAssertNil(written("xcodebuild.calls"), chosen)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: below.path), [], chosen)
        }
    }

    /// On a volume that ignores case a root can be typed in another case than the folder has.
    /// It is judged as the volume spells it; where the volume tells the two apart there is no
    /// such folder, and the script stops all the same.
    func testAPackagesRootBelowUsersIsRefusedInWhateverCaseItIsTyped() throws {
        let below = directory.appendingPathComponent("Users/someone/tmp")
        try FileManager.default.createDirectory(at: below, withIntermediateDirectories: true)
        let typed = directory.appendingPathComponent("users/someone/tmp").path
        let ignoresCase = FileManager.default.fileExists(atPath: typed)

        let run = try runScript("build_dmg.sh", environment: ["BRIOCHE_PACKAGES_ROOT": typed])

        XCTAssertEqual(run.status, 1, run.output)
        let expected = ignoresCase
            ? "the packages folder would lie below /Users/: \(typed)\n"
            : "cannot enter the folder BRIOCHE_PACKAGES_ROOT names: \(typed)\n"
        XCTAssertTrue(run.output.contains(expected), run.output)
        XCTAssertNil(written("xcodegen.calls"))
        XCTAssertNil(written("xcodebuild.calls"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: below.path), [])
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

    // MARK: - build_dmg.sh: the signing tool

    /// Sparkle's `sign_update` comes with the packages, which are gone when the script ends, and
    /// `update_appcast.sh` needs it afterwards. This build's takes the place of an earlier one;
    /// the DSA script of the same name is not it.
    func testTheSigningToolIsKeptWhenThePackagesFolderGoes() throws {
        let bin = "build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin"
        try write("this build's", to: "\(bin)/sign_update")
        try write("the DSA script", to: "\(bin)/old_dsa_scripts/sign_update")
        try write("an earlier build's", to: "build/release-tools/sign_update")

        let run = try runScript("build_dmg.sh")

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("build/release-tools/sign_update"), "this build's")
        let kept = directory.appendingPathComponent("build/release-tools/sign_update").path
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: kept), "it can be run, whatever the copied file's mode")
        let packages = try XCTUnwrap(written("packages.path"), "the archive is given a packages folder")
        XCTAssertFalse(FileManager.default.fileExists(atPath: packages))
    }

    /// The image does not need the tool, so its absence is said and stops nothing.
    func testPackagesWithoutASigningToolDoNotStopTheBuild() throws {
        try packages(in: "build/DerivedData/SourcePackages", reading: "debug")

        let run = try runScript("build_dmg.sh")

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertTrue(run.output.contains("the packages hold no sign_update"), run.output)
        XCTAssertNil(written("build/release-tools/sign_update"))
        XCTAssertEqual(written("build/Brioche.dmg"), "image")
    }

    // MARK: - make_dmg.sh: what may go into an image

    /// Any file counts: the executable, a helper, and a framework's binary behind its links. The
    /// strings sit between bytes that are no text, as in any binary.
    func testAnAppWithAUsersPathInAFileIsRefusedAndTheFilesAreNamed() throws {
        let literal = Self.compiled("/Users/someone/project/Source.swift")
        let app = try fakeApp([
            "Contents/Info.plist": Data("<plist/>".utf8),
            "Contents/MacOS/Omelette": literal,
            "Contents/Helpers/omelette-hook": literal,
            "Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle": literal,
        ])
        let framework = app.appendingPathComponent("Contents/Frameworks/Sparkle.framework").path
        try FileManager.default.createSymbolicLink(atPath: framework + "/Versions/Current", withDestinationPath: "B")
        try FileManager.default.createSymbolicLink(atPath: framework + "/Sparkle", withDestinationPath: "Versions/Current/Sparkle")

        let run = try makeImage(of: app.path)

        XCTAssertEqual(run.status, 1, run.output)
        for file in ["MacOS/Omelette", "Helpers/omelette-hook", "Frameworks/Sparkle.framework/Versions/B/Sparkle"] {
            XCTAssertTrue(run.output.contains("\(app.path)/Contents/\(file)\n"), "\(file) is named: \(run.output)")
        }
        XCTAssertFalse(run.output.contains("Info.plist"), "a clean file is not named")
        XCTAssertTrue(run.output.contains("hold an absolute /Users/ path"), run.output)
        XCTAssertNil(written("build/Brioche.dmg"))
    }

    /// The next steps of a release take whatever lies at the image's path.
    func testARefusalLeavesNoEarlierImageBehind() throws {
        try Data("earlier".utf8).write(to: directory.appendingPathComponent("build/Brioche.dmg"))
        let app = try fakeApp(["Contents/MacOS/Omelette": Self.compiled("/Users/someone/x")])

        let run = try makeImage(of: app.path)

        XCTAssertEqual(run.status, 1, run.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("build/Brioche.dmg").path))
    }

    /// Only "searched everything, found nothing" passes: with a file nobody could read the
    /// search has no answer, whatever it found in the others.
    func testAnAppWithAFileThatCannotBeReadIsRefused() throws {
        for executable in ["clean", "/Users/someone/x"] {
            let app = try fakeApp([
                "Contents/MacOS/Omelette": Self.compiled(executable),
                "Contents/Resources/locked": Data("clean".utf8),
            ])
            let locked = app.appendingPathComponent("Contents/Resources/locked").path
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)

            let run = try makeImage(of: app.path)

            XCTAssertEqual(run.status, 1, run.output)
            XCTAssertTrue(run.output.contains("could not read every file of \(app.path)\n"), run.output)
            XCTAssertNil(written("build/Brioche.dmg"))
            try FileManager.default.removeItem(at: app)
        }
    }

    /// Without its own flag, grep does not look behind a link it is given, and says "none found".
    func testALinkToAnAppIsSearchedToo() throws {
        let app = try fakeApp(["Contents/MacOS/Omelette": Self.compiled("/Users/someone/x")])
        let link = directory.appendingPathComponent("Latest.app").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: app.path)

        let run = try makeImage(of: link)

        XCTAssertEqual(run.status, 1, run.output)
        XCTAssertTrue(run.output.contains("hold an absolute /Users/ path"), run.output)
        XCTAssertNil(written("build/Brioche.dmg"))
    }

    /// Where a link points counts as a file's contents do, also when nothing is there.
    func testALinkThatPointsBelowUsersIsRefusedAndNamed() throws {
        let app = try fakeApp(["Contents/MacOS/Omelette": Self.compiled("clean")])
        try link("Contents/Resources", in: app, to: "/Users/someone/gone")

        let run = try makeImage(of: app.path)

        XCTAssertEqual(run.status, 1, run.output)
        XCTAssertTrue(run.output.contains("\(app.path)/Contents/Resources\n"), "the link is named: \(run.output)")
        XCTAssertTrue(run.output.contains("hold an absolute /Users/ path"), run.output)
        XCTAssertNil(written("build/Brioche.dmg"))
    }

    func testAFileAndALinkAreNamedTogether() throws {
        let app = try fakeApp(["Contents/MacOS/Omelette": Self.compiled("/Users/someone/x")])
        try link("Contents/Resources", in: app, to: "/Users/someone/gone")

        let run = try makeImage(of: app.path)

        XCTAssertEqual(run.status, 1, run.output)
        XCTAssertTrue(run.output.contains("\(app.path)/Contents/MacOS/Omelette\n"), "the file is named: \(run.output)")
        XCTAssertTrue(run.output.contains("\(app.path)/Contents/Resources\n"), "the link is named: \(run.output)")
        XCTAssertNil(written("build/Brioche.dmg"))
    }

    /// A framework's relative links, and an absolute one that points somewhere else.
    func testLinksThatPointElsewhereDoNotRefuseTheImage() throws {
        let framework = "Contents/Frameworks/Sparkle.framework"
        let app = try fakeApp(["\(framework)/Versions/A/Sparkle": Self.compiled("clean")])
        try link("\(framework)/Versions/Current", in: app, to: "A")
        try link("\(framework)/Sparkle", in: app, to: "Versions/Current/Sparkle")
        try link("Contents/elsewhere", in: app, to: temporary.path)

        let run = try makeImage(of: app.path)

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("build/Brioche.dmg"), "image")
    }

    /// An app given as a link: that link is not part of the app, the links in the app are.
    func testOnlyTheLinksInsideAnAppGivenAsALinkAreRead() throws {
        let app = try fakeApp(["Contents/MacOS/Omelette": Self.compiled("clean")], at: "Users/someone/Brioche.app")
        let latest = directory.appendingPathComponent("Latest.app").path
        try FileManager.default.createSymbolicLink(atPath: latest, withDestinationPath: app.path)

        let clean = try runScript("check_app_paths.sh", latest)
        XCTAssertEqual(clean.status, 0, clean.output)

        try link("Contents/Resources", in: app, to: "/Users/someone/gone")
        let refused = try runScript("check_app_paths.sh", latest)
        XCTAssertEqual(refused.status, 1, refused.output)
        XCTAssertTrue(refused.output.contains("\(latest)/Contents/Resources\n"), refused.output)
    }

    /// As with a file nobody could read: links that were not all found or read are no answer.
    func testLinksThatCannotBeReadRefuseTheImage() throws {
        let app = try fakeApp(["Contents/MacOS/Omelette": Self.compiled("clean")])
        try link("Contents/Resources", in: app, to: "elsewhere")

        for (tool, body) in [("find", "/usr/bin/find \"$@\"; exit 1"), ("readlink", "exit 1")] {
            try standIn(tool, body)

            let run = try makeImage(of: app.path)

            XCTAssertEqual(run.status, 1, "\(tool): \(run.output)")
            XCTAssertTrue(run.output.contains("could not read every file of \(app.path)\n"), "\(tool): \(run.output)")
            XCTAssertNil(written("build/Brioche.dmg"), tool)
            try FileManager.default.removeItem(at: directory.appendingPathComponent("bin/\(tool)"))
        }
    }

    /// Other absolute paths are no reason to refuse.
    func testAnAppWithoutAUsersPathBecomesAnImage() throws {
        let app = try fakeApp([
            "Contents/MacOS/Omelette": Self.compiled("/private/tmp/project/Source.swift"),
            "Contents/Helpers/omelette-hook": Self.compiled("~/Library/Application Support/UsageTracker"),
        ])

        let run = try makeImage(of: app.path)

        XCTAssertEqual(run.status, 0, run.output)
        XCTAssertEqual(written("build/Brioche.dmg"), "image")
    }

    // MARK: - notarize_dmg.sh: what may be uploaded

    /// The exported app is what the uploaded archive and the image were made for, so it is asked
    /// about before either route talks to Apple.
    func testNothingIsUploadedForAnExportedAppWithAUsersPath() throws {
        try releaseBuild(archived: "clean", exported: "/Users/someone/x")

        for route in [[:], ["NOTARY_PROFILE": "test"]] {
            let run = try runScript("notarize_dmg.sh", environment: route)

            XCTAssertEqual(run.status, 1, run.output)
            XCTAssertTrue(run.output.contains("build/export/Brioche.app/Contents/MacOS/Omelette\n"), run.output)
            XCTAssertTrue(run.output.contains("nothing was uploaded"), run.output)
            XCTAssertNil(written("xcodebuild.calls"), run.output)
            XCTAssertNil(written("xcrun.calls"), run.output)
        }
    }

    /// The default route uploads the archive, which can be newer than the export beside it.
    func testNothingIsUploadedForAnArchivedAppWithAUsersPath() throws {
        try releaseBuild(archived: "/Users/someone/x", exported: "clean")

        let run = try runScript("notarize_dmg.sh")

        XCTAssertEqual(run.status, 1, run.output)
        XCTAssertTrue(run.output.contains("Products/Applications/Brioche.app/Contents/MacOS/Omelette\n"), run.output)
        XCTAssertTrue(run.output.contains("nothing was uploaded"), run.output)
        XCTAssertNil(written("xcodebuild.calls"), run.output)
        XCTAssertNil(written("xcrun.calls"), run.output)
    }

    /// The same build without such a path goes to Apple on both routes.
    func testABuildWithoutAUsersPathIsNotarizedOnBothRoutes() throws {
        try releaseBuild(archived: "clean", exported: "clean")

        let throughXcode = try runScript("notarize_dmg.sh")
        XCTAssertEqual(throughXcode.status, 0, throughXcode.output)
        XCTAssertEqual(written("xcodebuild.calls")?.hasPrefix("-exportNotarizedApp"), true)
        XCTAssertEqual(written("build/Brioche.dmg"), "image")

        let throughAProfile = try runScript("notarize_dmg.sh", environment: ["NOTARY_PROFILE": "test"])
        XCTAssertEqual(throughAProfile.status, 0, throughAProfile.output)
        XCTAssertEqual(written("xcrun.calls")?.contains("notarytool submit"), true)
    }

    // MARK: - Helpers

    private struct Run {
        let status: Int32
        let output: String
    }

    /// A script of the copy, with the stand-ins first on PATH, BRIOCHE_PACKAGES_ROOT and TMPDIR in
    /// the test's directory and nothing else of this process's environment (an App Store Connect
    /// key in it would change what build_dmg.sh passes on); `environment` adds to that or replaces
    /// it. Stdout and stderr together.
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

    /// A folder's path with every link in it followed, as `pwd -P` prints it. Foundation's own
    /// call drops the leading `/private`.
    private func resolved(_ folder: URL) throws -> String {
        let path = try XCTUnwrap(realpath(folder.path, nil), folder.path)
        defer { free(path) }
        return String(cString: path)
    }

    /// `make_dmg.sh` on an app, for the image the other scripts make.
    private func makeImage(of app: String) throws -> Run {
        try runScript("make_dmg.sh", app, directory.appendingPathComponent("build/Brioche.dmg").path)
    }

    /// Puts a shell script in the place of `tool` for the scripts under test.
    private func standIn(_ tool: String, _ body: String) throws {
        let url = directory.appendingPathComponent("bin/\(tool)")
        try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// A file in the test's directory, with the folders it lies in.
    private func write(_ text: String, to name: String) throws {
        let url = directory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// The text of a file a script or a stand-in left in the directory; nil when there is none.
    private func written(_ name: String) -> String? {
        try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What `build_dmg.sh` leaves for `notarize_dmg.sh`: the archive, the export, the options it
    /// exported with and the image. Each app's executable holds the string it is given.
    private func releaseBuild(archived: String, exported: String) throws {
        let archive = "build/UsageTracker.xcarchive/Products/Applications/Brioche.app"
        try fakeApp(["Contents/MacOS/Omelette": Self.compiled(archived)], at: archive)
        try fakeApp(["Contents/MacOS/Omelette": Self.compiled(exported)])
        try "<plist/>".write(to: directory.appendingPathComponent("scripts/exportOptions.plist"), atomically: true, encoding: .utf8)
        try "image".write(to: directory.appendingPathComponent("build/Brioche.dmg"), atomically: true, encoding: .utf8)
    }

    /// A `Brioche.app`, by default the exported one, with one file per entry (path inside the
    /// app, contents).
    @discardableResult
    private func fakeApp(_ files: [String: Data], at place: String = "build/export/Brioche.app") throws -> URL {
        let app = directory.appendingPathComponent(place)
        for (path, contents) in files {
            let file = app.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: file)
        }
        return app
    }

    /// A symbolic link in an app, to a target that need not be there.
    private func link(_ path: String, in app: URL, to target: String) throws {
        try FileManager.default.createSymbolicLink(atPath: app.appendingPathComponent(path).path, withDestinationPath: target)
    }

    /// A string as it lies in a binary: after a Mach-O's first bytes, a NUL on each side.
    private static func compiled(_ literal: String) -> Data {
        Data([0xCF, 0xFA, 0xED, 0xFE, 0x00]) + Data(literal.utf8) + Data([0x00])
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
