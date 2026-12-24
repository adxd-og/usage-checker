import SwiftUI

/// Settings › General › Project names (spec 2026-12-23 features 4.5 § F8): the names you gave, each
/// with its folder and a Remove. A folder that is no longer there is listed too.
struct ProjectNamesSection: View {
    @ObservedObject private var model = ProjectAliasModel.shared
    /// What the last Remove of a row could not do, by folder.
    @State private var failures: [String: ProjectRenameFailure] = [:]

    var body: some View {
        let rows = ProjectAliasCopy.rows(model.aliases)
        SettingsSection(
            header: ProjectAliasCopy.namesHeader, footer: ProjectAliasCopy.namesFooter,
            note: ProjectAliasCopy.note(model.problem)
        ) {
            if rows.isEmpty {
                SettingsRow(title: ProjectAliasCopy.noNames) { EmptyView() }
            }
            ForEach(rows) { row in
                SettingsRow(
                    title: row.title, caption: row.caption, error: failures[row.id].map(ProjectAliasCopy.failure)
                ) {
                    Button(ProjectAliasCopy.removeButton) { remove(row.id) }
                        .buttonStyle(.settings)
                        .accessibilityLabel(ProjectAliasCopy.removeLabel(row.title))
                }
            }
        }
    }

    private func remove(_ folder: String) {
        Task { failures[folder] = await model.remove(folder) }
    }
}
