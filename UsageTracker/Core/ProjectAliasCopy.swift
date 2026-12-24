import Foundation

/// The words around a project you renamed (spec 2026-12-23 features 4.5 § F8).
enum ProjectAliasCopy {
    /// "Folder: ~/Desktop/Usage tracker". A folder's name can hold what draws nothing or turns the
    /// text around; here it is written out.
    static func folder(_ path: String, home: String = NSHomeDirectory()) -> String {
        "Folder: \(AgentToolSummary.legibleName(SettingsCopy.tildePath(path, home: home)))"
    }

    /// What VoiceOver adds to a row that has no words of its own for it; nothing for a project that
    /// goes by its own name.
    static func hint(folder path: String?, home: String = NSHomeDirectory()) -> String {
        path.map { folder($0, home: home) } ?? ""
    }

    /// A row's tooltip, with the folder behind the name you gave. `path` is nil for a project that
    /// goes by its own name.
    static func help(_ words: String, folder path: String?, home: String = NSHomeDirectory()) -> String {
        guard let path else { return words }
        return "\(words). \(folder(path, home: home))"
    }
}
