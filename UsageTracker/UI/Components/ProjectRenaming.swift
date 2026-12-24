import AppKit
import SwiftUI

extension View {
    /// "Rename project…" in a live row's context menu, and the field it opens under the row (spec
    /// 2026-12-23 features 4.5 § F8). `inset`: the row's text edge. `onEditing` hears the field open
    /// and close, for a list that must stand still meanwhile.
    func projectRenaming(
        _ session: AgentSession, inset: CGFloat = 0, onEditing: @escaping (Bool) -> Void = { _ in }
    ) -> some View {
        modifier(ProjectRenaming(folder: ProjectAliasRules.folder(of: session), inset: inset, onEditing: onEditing))
    }

    /// Every menu of the app, as it opens and as it closes.
    func onMenuTracking(_ action: @escaping (Bool) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in action(true) }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in action(false) }
    }
}

/// Under the row and not in an alert or a sheet: another window that takes the keyboard closes the
/// island.
private struct ProjectRenaming: ViewModifier {
    let folder: String?
    let inset: CGFloat
    let onEditing: (Bool) -> Void

    /// The folder being named, as it was when the field opened.
    @State private var naming: String?

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content.contextMenu {
                if let folder {
                    Button(ProjectAliasCopy.menuItem) { begin(folder) }
                }
            }
            if let naming {
                ProjectNameField(folder: naming, close: close)
                    .id(naming)
                    .padding(.horizontal, inset)
                    .padding(.bottom, OMSpacing.s)
            }
        }
        // The row went with its field open.
        .onDisappear(perform: close)
    }

    /// The list hears of it before the row grows: it goes back to the height the row has now.
    private func begin(_ folder: String) {
        guard naming == nil else { return }
        onEditing(true)
        naming = folder
    }

    private func close() {
        guard naming != nil else { return }
        naming = nil
        onEditing(false)
    }
}

/// Return or Save keeps the name. Cancel, Esc and the keyboard going elsewhere end the field with
/// nothing saved, so it is never left open behind another task. In the island Esc is the island's: it
/// takes the keyboard from the field, which is the same end.
struct ProjectNameField: View {
    let folder: String
    let close: () -> Void
    /// What the field opened with: saving it untouched changes nothing.
    private let given: String

    /// What can have the keyboard here: Tab goes on to the buttons where macOS lets it.
    private enum Part: Hashable { case name, save, cancel }

    @State private var text: String
    @State private var failure: ProjectRenameFailure?
    @State private var isSaving = false
    @FocusState private var focus: Part?

    init(folder: String, close: @escaping () -> Void) {
        self.folder = folder
        self.close = close
        given = ProjectAliasModel.shared.aliases.name(path: folder)
        _text = State(initialValue: ProjectAliasModel.shared.aliases.name(path: folder))
    }

    var body: some View {
        // The buttons stand under the field: a row in the island can be 220 points wide.
        VStack(alignment: .leading, spacing: OMSpacing.s) {
            TextField(ProjectAliasCopy.fieldLabel, text: $text, prompt: Text(ProjectAliasCopy.fieldPrompt(folder)))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: OMKeyValueRow.captionSize))
                .focused($focus, equals: .name)
                .onSubmit(save)
            HStack(spacing: OMSpacing.s) {
                Button(ProjectAliasCopy.saveButton, action: save)
                    .buttonStyle(.omCapsule(.small))
                    .focused($focus, equals: .save)
                    .disabled(isSaving)
                Button(ProjectAliasCopy.cancelButton, action: close)
                    .buttonStyle(.omCapsule(.small))
                    .focused($focus, equals: .cancel)
            }
            Text(ProjectAliasCopy.fieldNote(folder))
                .font(.system(size: OMKeyValueRow.captionSize))
                .foregroundStyle(.om(.secondary))
                .fixedSize(horizontal: false, vertical: true)
            if let failure {
                Text(ProjectAliasCopy.failure(failure))
                    .font(.system(size: OMKeyValueRow.captionSize))
                    .foregroundStyle(.omWords(SettingsRowRules.errorToken))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onExitCommand(perform: close)
        .background(FieldWindow(onResignKey: { if !isSaving { close() } }))
        .task { focus = .name }
        .onChange(of: focus) { _, now in
            if now == nil { keyboardLeft() }
        }
    }

    /// A click on Save can take the keyboard from the field before it counts: the end waits for the
    /// mouse button to come up, and asks again.
    private func keyboardLeft() {
        Task {
            repeat {
                try? await Task.sleep(for: .milliseconds(100))
            } while NSEvent.pressedMouseButtons != 0
            if ProjectAliasRules.fieldEnds(hasKeyboard: focus != nil, isSaving: isSaving) { close() }
        }
    }

    private func save() {
        guard !isSaving else { return }
        guard text != given else { return close() }
        isSaving = true
        Task {
            failure = await ProjectAliasModel.shared.rename(folder, to: text)
            isSaving = false
            if failure == nil { close() } else { focus = .name }
        }
    }
}

/// Gives the keyboard to the window the field is in, for a right click opens a menu in a window that
/// stands behind another one; and says when that window loses it.
private struct FieldWindow: NSViewRepresentable {
    let onResignKey: () -> Void

    func makeNSView(context: Context) -> WindowView { WindowView() }
    func updateNSView(_ nsView: WindowView, context: Context) { nsView.onResignKey = onResignKey }

    final class WindowView: NSView {
        var onResignKey: () -> Void = {}

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            guard let window else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(resignedKey), name: NSWindow.didResignKeyNotification, object: window
            )
            guard !window.isKeyWindow else { return }
            // The island is a panel that types without bringing the app forward.
            if !window.styleMask.contains(.nonactivatingPanel) { NSApp.activate() }
            window.makeKey()
        }

        @objc private func resignedKey() { onResignKey() }
    }
}
