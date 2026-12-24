import Foundation

/// The words around a project you renamed (spec 2026-12-23 features 4.5 § F8).
enum ProjectAliasCopy {
    static let menuItem = "Rename project…"
    static let fieldLabel = "Project name"
    static let saveButton = "Save"
    static let cancelButton = "Cancel"
    /// The section of Settings › General that lists the names.
    static let namesHeader = "Project names"
    /// Where `ProjectAliasStore` keeps them.
    static let namesFolder = "~/Library/Application Support/UsageTracker"

    /// Under the field: the folder that gets the name, which need not be the one the agent is in now.
    static func fieldNote(_ path: String, home: String = NSHomeDirectory()) -> String {
        "\(folder(path, home: home)). Up to \(ProjectAliasRules.maxCharacters) characters; leave it empty to use the folder's own name."
    }

    static func failure(_ failure: ProjectRenameFailure) -> String {
        switch failure {
        case .tooMany:
            return "Brioche keeps \(ProjectAliasRules.maxAliases) project names. Remove one in \(SettingsPath.path(.general, namesHeader))."
        case .unreadable:
            return "Nothing was saved: Brioche can't open project-aliases.json in \(namesFolder)."
        case .notAFile:
            return "Nothing was saved: project-aliases.json in \(namesFolder) is a link or a folder, not a file of its own."
        case .notSaved:
            return "The name couldn't be saved."
        }
    }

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
