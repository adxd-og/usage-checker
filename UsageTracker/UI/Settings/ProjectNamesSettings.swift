import SwiftUI
import UniformTypeIdentifiers

/// Settings › General › Project names (spec 2026-12-23 features 4.5 § F8): the names you gave, each
/// with its folder and a Remove. A folder that is no longer there is listed too.
struct ProjectNamesSection: View {
    @ObservedObject private var model = ProjectAliasModel.shared
    /// What the last Remove of a row could not do, by folder.
    @State private var failures: [String: ProjectRenameFailure] = [:]
    /// The system's panel is open.
    @State private var isChoosing = false
    /// The folder chosen in it, while its name is typed.
    @State private var adding: String?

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
            if let adding {
                ProjectNameField(folder: adding) { self.adding = nil }
                    .id(adding)
                    .padding(.horizontal, SettingsRowRules.horizontalPadding)
                    .padding(.vertical, SettingsRowRules.verticalPadding)
            } else {
                SettingsRow(title: ProjectAliasCopy.addTitle) {
                    Button(ProjectAliasCopy.addButton) { isChoosing = true }
                        .buttonStyle(.settings)
                }
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { adding = ProjectAliasRules.folder(picked: url) }
        }
        .fileDialogMessage(Text(ProjectAliasCopy.addMessage))
    }

    private func remove(_ folder: String) {
        Task { failures[folder] = await model.remove(folder) }
    }
}
