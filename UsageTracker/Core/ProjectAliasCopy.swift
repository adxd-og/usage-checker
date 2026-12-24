import Foundation

/// A name in Settings › General's list.
struct ProjectNameRow: Equatable, Identifiable, Sendable {
    /// The folder's path.
    let id: String
    let title: String
    let caption: String
}

/// The words around a project you renamed (spec 2026-12-23 features 4.5 § F8).
enum ProjectAliasCopy {
    static let menuItem = "Rename project…"
    static let fieldLabel = "Project name"
    static let saveButton = "Save"
    static let cancelButton = "Cancel"
    /// The section of Settings › General that lists the names.
    static let namesHeader = "Project names"
    static let noNames = "Every project goes by its folder's name"
    static let addButton = "Add…"
    static let addTitle = "Name a folder"
    /// In the system's panel.
    static let addMessage = "Choose the folder the project's chats are started in."
    static let namesFooter = "\(menuItem) in the menu of a running agent's row, in the island or on the Agents tab, names its project; \(addButton) names any folder. A name is for the chats started in that folder, not in the folders inside it. Brioche, its notifications, the CLI and the MCP server use it; the folder keeps its own."
    static let removeButton = "Remove"

    static func removeLabel(_ name: String) -> String {
        "Remove the name \(name)"
    }

    /// The line under the list while the last read of the file was not whole. It says how the file is
    /// kept, so that it is true before the next change and after it.
    static func note(_ problem: ProjectNamesProblem?) -> SettingsCaption? {
        let text: String
        switch problem {
        case nil: return nil
        case .notWhole:
            text = "Brioche couldn't read all of the file with these names. When a name changes, the damaged file is kept as \(ProjectAliasStore.damagedName) in \(namesFolder), unless one is there already."
        case .unreadable:
            text = "Brioche can't open the file with these names, project-aliases.json in \(namesFolder). Until it can, no name is added or removed."
        case .notAFile:
            text = "project-aliases.json in \(namesFolder) is a link or a folder, and Brioche leaves it alone. Until it is gone, no name is added or removed."
        }
        return SettingsCaption(text: text, token: .warning)
    }

    /// By name, then by folder: two folders can have one name.
    static func rows(_ aliases: ProjectAliases, home: String = NSHomeDirectory()) -> [ProjectNameRow] {
        aliases.names
            .sorted { ($0.value, $0.key) < ($1.value, $1.key) }
            .map { folder, name in
                ProjectNameRow(
                    id: folder, title: name,
                    caption: AgentToolSummary.legibleName(SettingsCopy.tildePath(folder, home: home))
                )
            }
    }

    /// Where `ProjectAliasStore` keeps them.
    static let namesFolder = "~/Library/Application Support/UsageTracker"

    /// In the empty field: what the project goes by without your name for it.
    static func fieldPrompt(_ path: String) -> String {
        AgentToolSummary.shownProject(ProjectName.display(path: path))
    }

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
