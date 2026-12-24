import XCTest

/// Spec 2026-12-23 backlog closure § P8, line 85: "no `@AppStorage(` without `store:` in the app target,
/// no `UserDefaults.standard` outside `AppDefaults`". It stands as a test because a line that goes round
/// the door compiles and works, and the first test that writes through it writes the settings of whoever
/// runs the tests.
///
/// A source scan: it reads the sources this run was compiled from, and no preferences.
final class AppDefaultsSourceScanTests: XCTestCase {
    /// The folders with code that runs inside the app, and so inside a test host.
    private static let folders = ["UsageTracker", "SharedUI", "CLICore", "KeepAwakeCore", "UsageTrackerWidget"]
    private static let door = "UsageTracker/Core/AppDefaults.swift"
    private static let settings = "UsageTracker/Core/Settings.swift"

    /// What is wrong with a line of the file at `path`; nil where nothing is. A declaration stands on one
    /// line, store and all, so that a line can be judged by itself.
    private static func fault(_ line: String, in path: String) -> String? {
        guard path != door, !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { return nil }
        func has(_ pattern: String) -> Bool { line.range(of: pattern, options: .regularExpression) != nil }
        if has(#"\bAppStorage(<[^>]*>)?(\.init)?\("#) {
            if path == settings { return "a setting of the store is a @StoredSetting" }
            if !has(#"store: AppDefaults\.store\)"#) { return "say store: AppDefaults.store on the same line" }
        }
        if has(#"\bUserDefaults\.standard\b|\bUserDefaults(\.init)?\(|\bin: \.standard\b|\bUserDefaults\?? = \."#) {
            return "say AppDefaults.store"
        }
        return nil
    }

    func testNoLineOfTheAppGoesRoundAppDefaults() throws {
        let view = "UsageTracker/UI/Some.swift"
        for line in [
            #"@AppStorage("tab") private var tab = "all""#,
            #"_tab = AppStorage(wrappedValue: "all", "tab")"#,
            #"let tab = AppStorage<String>(wrappedValue: "all", "tab")"#,
            #"@AppStorage("tab", store: .standard) private var tab = "all""#,
            "UserDefaults.standard.set(true, forKey: key)",
            "let store = UserDefaults(suiteName: name)",
            "rules.isOpen(in: .standard)",
            "private let store: UserDefaults = .standard",
        ] {
            XCTAssertNotNil(Self.fault(line, in: view), line)
        }
        XCTAssertNotNil(Self.fault(#"@AppStorage("tab", store: AppDefaults.store) var tab = "all""#, in: Self.settings))
        for line in [
            #"@AppStorage("tab", store: AppDefaults.store) private var tab = "all""#,
            #"@StoredSetting("tab") var tab: String = Defaults.tab"#,
            "// `UserDefaults.standard` in a comment",
            "choice: PetChoice = .standard",
            "publisher(for: UserDefaults.didChangeNotification)",
        ] {
            XCTAssertNil(Self.fault(line, in: view), line)
        }

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var read: Set<String> = []
        var found: [String] = []
        for folder in Self.folders {
            let files = try XCTUnwrap(FileManager.default.enumerator(atPath: root.appendingPathComponent(folder).path))
            for case let file as String in files where file.hasSuffix(".swift") {
                let path = "\(folder)/\(file)"
                read.insert(path)
                let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
                for (index, line) in text.components(separatedBy: "\n").enumerated() {
                    if let fault = Self.fault(line, in: path) { found.append("\(path):\(index + 1): \(fault)") }
                }
            }
        }
        XCTAssertTrue(read.isSuperset(of: [Self.door, Self.settings]), "read \(read.count) files, not the app's")
        XCTAssertEqual(found, [])
    }
}
