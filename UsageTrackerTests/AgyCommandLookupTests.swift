import XCTest
@testable import Omelette

/// `AgyCommand.executablePath` (spec 2026-10-16-antigravity-argon § "Package 2", Design:
/// "`AGY_BIN`, then `~/.local/bin/agy`, then `PATH`"; since 2026-12-23 Homebrew's two
/// folders come after them). A menu-bar app started by launchd
/// does not inherit the login shell's PATH, so the lookup is a rule on the environment
/// it is given, with no shell. `isExecutable` stands in for the file system.
final class AgyCommandLookupTests: XCTestCase {
    private let home = "/home/omelette"

    private func lookup(_ environment: [String: String], executables: Set<String>) -> String? {
        AgyCommand.executablePath(
            environment: environment, homeDirectory: home,
            isExecutable: { executables.contains($0) }, resolvingLinks: { $0 }
        )
    }

    func testAGYBINWinsWhenItNamesAnExecutable() {
        XCTAssertEqual(
            lookup(["AGY_BIN": "/opt/agy/bin/agy", "PATH": "/usr/local/bin"],
                   executables: ["/opt/agy/bin/agy", "/home/omelette/.local/bin/agy", "/usr/local/bin/agy"]),
            "/opt/agy/bin/agy"
        )
    }

    func testAGYBINUnderTheHomeFolderIsExpanded() {
        XCTAssertEqual(
            lookup(["AGY_BIN": "~/tools/agy"], executables: ["/home/omelette/tools/agy", "/home/omelette/.local/bin/agy"]),
            "/home/omelette/tools/agy"
        )
    }

    func testAnAGYBINWithNothingBehindItFallsThroughToTheLocalBin() {
        XCTAssertEqual(
            lookup(["AGY_BIN": "/opt/agy/bin/agy"], executables: ["/home/omelette/.local/bin/agy"]),
            "/home/omelette/.local/bin/agy"
        )
    }

    func testTheLocalBinComesBeforePATH() {
        XCTAssertEqual(
            lookup(["PATH": "/opt/homebrew/bin:/usr/bin"], executables: ["/opt/homebrew/bin/agy", "/home/omelette/.local/bin/agy"]),
            "/home/omelette/.local/bin/agy"
        )
    }

    func testPATHIsSearchedInOrderSkippingRelativeAndEmptyEntries() {
        XCTAssertEqual(
            lookup(["PATH": "bin::/usr/local/bin/:/opt/homebrew/bin"],
                   executables: ["bin/agy", "/usr/local/bin/agy", "/opt/homebrew/bin/agy"]),
            "/usr/local/bin/agy"
        )
    }

    /// An app started from Finder has the system's PATH only, and Homebrew's folders are not
    /// on it.
    func testAnAgyFromHomebrewIsFoundWithoutItsFolderOnPATH() {
        let finder = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        XCTAssertEqual(lookup(finder, executables: ["/opt/homebrew/bin/agy"]), "/opt/homebrew/bin/agy")
        XCTAssertEqual(lookup(finder, executables: ["/usr/local/bin/agy"]), "/usr/local/bin/agy")
    }

    func testPATHComesBeforeHomebrewsFolders() {
        XCTAssertEqual(
            lookup(["PATH": "/opt/tools/bin"], executables: ["/opt/tools/bin/agy", "/opt/homebrew/bin/agy"]),
            "/opt/tools/bin/agy"
        )
    }

    /// The whole order, in the one case that asks every place.
    func testEveryPlaceIsAskedInOrderBeforeThereIsNoAgy() {
        var asked: [String] = []
        let found = AgyCommand.executablePath(
            environment: ["AGY_BIN": "/opt/agy/bin/agy", "PATH": "/opt/tools/bin"],
            homeDirectory: home,
            isExecutable: {
                asked.append($0)
                return false
            }
        )
        XCTAssertNil(found)
        XCTAssertEqual(asked, [
            "/opt/agy/bin/agy", "/home/omelette/.local/bin/agy", "/opt/tools/bin/agy",
            "/opt/homebrew/bin/agy", "/usr/local/bin/agy",
        ])
    }

    /// A bare `AGY_BIN` name is resolved as the fleet resolves it (`locateBin`): in PATH's
    /// absolute entries, in order. It wins over `~/.local/bin/agy` and a plain `agy` on
    /// PATH, and a relative entry never answers for it.
    func testABareAGYBINNameIsLookedUpInThePATHEntries() {
        XCTAssertEqual(
            lookup(["AGY_BIN": "agy-beta", "PATH": "bin::/usr/local/bin:/opt/agy/bin/"],
                   executables: ["bin/agy-beta", "/opt/agy/bin/agy-beta", "/home/omelette/.local/bin/agy", "/usr/local/bin/agy"]),
            "/opt/agy/bin/agy-beta"
        )
    }

    /// A bare name is looked up where the plain one is, but for the installer's own file.
    func testABareAGYBINNameIsFoundInHomebrewsFoldersToo() {
        XCTAssertEqual(
            lookup(["AGY_BIN": "agy-beta", "PATH": "/usr/bin:/bin"],
                   executables: ["/usr/local/bin/agy-beta", "/home/omelette/.local/bin/agy", "/opt/homebrew/bin/agy"]),
            "/usr/local/bin/agy-beta"
        )
    }

    /// A bare name that neither PATH nor Homebrew's folders hold is no agy: the installer's
    /// `~/.local/bin/agy` and a plain `agy` on PATH are not the binary the user named.
    func testABareAGYBINNameFoundNowhereIsNoAgy() {
        XCTAssertNil(
            lookup(["AGY_BIN": "agy-beta", "PATH": "/usr/local/bin"],
                   executables: ["agy-beta", "/home/omelette/.local/bin/agy", "/usr/local/bin/agy"])
        )
    }

    /// An absolute `AGY_BIN` is used as it is, never searched for on PATH.
    func testAnAbsoluteAGYBINIsNotSearchedForOnPATH() {
        XCTAssertEqual(
            lookup(["AGY_BIN": "/opt/agy/bin/agy", "PATH": "/opt/agy/bin/agy:/usr/local/bin"],
                   executables: ["/opt/agy/bin/agy", "/opt/agy/bin/agy/agy", "/usr/local/bin/agy"]),
            "/opt/agy/bin/agy"
        )
    }

    /// Session ruling of 2026-12-23: a link into an application is an editor's launcher, which
    /// must never be started unattended. It is skipped wherever it lies, and the search goes on.
    func testAnEditorsLauncherNamedAgyIsSkippedInEveryFolder() {
        let launcher = "/Applications/Antigravity.app/Contents/Resources/app/bin/antigravity"
        let cask = "/opt/homebrew/Caskroom/antigravity-cli/1.6.2/agy"
        let places = [
            "/home/omelette/.local/bin/agy", "/opt/tools/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy",
        ]
        for place in places {
            func found(leadingTo target: String) -> String? {
                AgyCommand.executablePath(
                    environment: ["PATH": "/opt/tools/bin"], homeDirectory: home,
                    isExecutable: { $0 == place }, resolvingLinks: { _ in target }
                )
            }
            XCTAssertNil(found(leadingTo: launcher), place)
            XCTAssertEqual(found(leadingTo: cask), place)
        }
        XCTAssertEqual(
            AgyCommand.executablePath(
                environment: ["PATH": "/opt/old/bin:/opt/tools/bin"], homeDirectory: home,
                isExecutable: { $0 == "/opt/old/bin/agy" || $0 == "/opt/tools/bin/agy" },
                resolvingLinks: { $0 == "/opt/old/bin/agy" ? launcher : $0 }
            ),
            "/opt/tools/bin/agy"
        )
    }

    /// Release 4.5 fix list § G2, item 81: the Mac's file system finds the same file whatever the
    /// case of its path.
    func testAPathIntoAnApplicationIsOneWhateverItsCase() {
        for path in [
            "/Applications/Antigravity.app/Contents/Resources/bin/agy",
            "/Applications/Antigravity.APP/contents/Resources/bin/agy",
            "/Applications/x.App/CONTENTS/MacOS/agy",
        ] {
            XCTAssertTrue(AgyCommand.isInsideAnApplication(path), path)
        }
        for path in [
            "/opt/homebrew/bin/agy", "/home/omelette/.local/bin/agy",
            "/opt/myapp/Contents/agy", "/opt/MYAPP/CONTENTS/agy",
        ] {
            XCTAssertFalse(AgyCommand.isInsideAnApplication(path), path)
        }
    }

    func testALauncherInAnApplicationSpeltInAnotherCaseIsSkipped() {
        XCTAssertNil(AgyCommand.executablePath(
            environment: [:], homeDirectory: home,
            isExecutable: { $0 == "/opt/homebrew/bin/agy" },
            resolvingLinks: { _ in "/Applications/Antigravity.APP/contents/Resources/bin/agy" }
        ))
    }

    /// A full path in `AGY_BIN` is the user's word. A bare name is looked up, so it is not.
    func testAnExplicitPathIsTakenAsGivenWhateverItLeadsTo() {
        func found(_ bin: String, at place: String) -> String? {
            AgyCommand.executablePath(
                environment: ["AGY_BIN": bin, "PATH": "/opt/tools/bin"], homeDirectory: home,
                isExecutable: { $0 == place },
                resolvingLinks: { _ in "/Applications/Antigravity.app/Contents/Resources/app/bin/antigravity" }
            )
        }
        XCTAssertEqual(found("/opt/old/bin/agy", at: "/opt/old/bin/agy"), "/opt/old/bin/agy")
        XCTAssertEqual(found("~/old/agy", at: "/home/omelette/old/agy"), "/home/omelette/old/agy")
        XCTAssertNil(found("agy-old", at: "/opt/tools/bin/agy-old"))
    }

    func testNoAgyAnywhereIsNil() {
        XCTAssertNil(lookup(["PATH": "/usr/bin:/bin"], executables: []))
        XCTAssertNil(lookup([:], executables: ["/usr/bin/agy"]), "no PATH means no PATH entries")
    }

    func testInstalledMeansTheLookupFindsOne() {
        let named = ["AGY_BIN": "/opt/agy/bin/agy"]
        XCTAssertTrue(AgyCommand.isInstalled(environment: named, homeDirectory: home, isExecutable: { $0 == "/opt/agy/bin/agy" }))
        XCTAssertFalse(AgyCommand.isInstalled(environment: named, homeDirectory: home, isExecutable: { _ in false }))
    }
}
