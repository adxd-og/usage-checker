import Combine
import Foundation

/// The names you gave your projects, for whoever shows one (spec 2026-12-23 features 4.5 § F8).
/// A name that could not be saved is not shown.
@MainActor
final class ProjectAliasModel: ObservableObject {
    static let shared = ProjectAliasModel()

    @Published private(set) var aliases = ProjectAliases.none
    /// What the last read of the file met, for the line under the list in Settings.
    @Published private(set) var problem: ProjectNamesProblem?
    /// Called after `aliases` has changed. `@Published` tells its observers before.
    var onChange: ((ProjectAliases) -> Void)?

    private let store: ProjectAliasStore

    init(store: ProjectAliasStore = .shared) {
        self.store = store
    }

    /// At launch, before the first row is made: one small read.
    func load() {
        let reading = store.read()
        met(reading.problem)
        if let names = reading.names { take(names) }
    }

    /// nil when `folder` has the name now.
    func rename(_ folder: String, to typed: String) async -> ProjectRenameFailure? {
        let saved = await store.rename(folder, to: typed, over: aliases.names)
        met(await store.problem)
        switch saved {
        case .names(let names):
            take(names)
            return nil
        case .refused(let failure):
            return failure
        }
    }

    func remove(_ folder: String) async -> ProjectRenameFailure? {
        await rename(folder, to: "")
    }

    private func met(_ problem: ProjectNamesProblem?) {
        if problem != self.problem { self.problem = problem }
    }

    private func take(_ names: [String: String]) {
        guard names != aliases.names else { return }
        aliases = ProjectAliases(names)
        onChange?(aliases)
    }
}
