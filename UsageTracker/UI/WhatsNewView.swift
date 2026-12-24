import AppKit
import SwiftUI

enum WhatsNewLayout {
    static let width: CGFloat = 560
    static let padding: CGFloat = 24
    /// The heading and the bar with Done, with the space around them.
    static let chrome: CGFloat = 160
    /// A title and two lines of text, padded as a Settings row.
    static let cardHeight: CGFloat = 72
    /// The control's row under them: a name and where it is.
    static let controlHeight: CGFloat = 46
    /// An older release's name above its cards.
    static let headerHeight: CGFloat = 46
    static let minimumHeight: CGFloat = 260

    /// As tall as its cards, cut to the display as Settings is (`SettingsWindowLayout.height`).
    static func height(cards: Int, controls: Int, olderReleases: Int, availableHeight: CGFloat?) -> CGFloat {
        let wanted = chrome + CGFloat(cards) * cardHeight + CGFloat(controls) * controlHeight
            + CGFloat(olderReleases) * headerHeight
        let room = availableHeight.map { $0 - SettingsWindowLayout.screenMargin } ?? wanted
        return max(minimumHeight, min(wanted, room))
    }
}

/// What's new: the cards of the releases it was given, each with its control. `WhatsNewControlRules`
/// decides the control, `WhatsNewModel` carries it out.
struct WhatsNewView: View {
    let releases: [WhatsNewRelease]
    let openedBy: WhatsNewOpener
    let height: CGFloat
    /// Closes the window.
    let onDone: () -> Void

    @StateObject private var model = WhatsNewModel(effects: .live())
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var hookSupport = ClaudeHookSupport.shared
    @ObservedObject private var hotkeys = HotkeyStatus.shared

    private var facts: WhatsNewFacts {
        WhatsNewFacts(
            settings: settings, model: model, allowedHooks: hookSupport.allowed, refusals: hotkeys.refusals
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionSpacing) {
                    if let newest = releases.first {
                        Text(WhatsNewCopy.heading(newest.version))
                            .font(OMFont.screenTitle)
                            .foregroundStyle(.om(.text))
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(releases) { release in
                        SettingsSection(
                            header: WhatsNewCopy.sectionHeader(release.version, newest: releases.first?.version)
                        ) {
                            ForEach(release.cards) { card in cardView(card) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(WhatsNewLayout.padding)
            }
            HStack(spacing: OMSpacing.m) {
                SettingsCaptionText(caption: SettingsCaption(text: WhatsNewCopy.whereToFindIt, token: .secondary))
                Button(WhatsNewCopy.doneButton, action: onDone)
                    .keyboardShortcut(closing(.defaultAction))
                    .glassProminentButtonStyle()
            }
            .padding(.horizontal, WhatsNewLayout.padding)
            .padding(.vertical, OMSpacing.l)
        }
        .frame(width: WhatsNewLayout.width, height: height)
        // Settings' own backdrop.
        .background {
            ZStack {
                OMWindowBackground()
                Rectangle()
                    .fill(.om(.windowTint))
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
        }
        .background { escCloses }
        .task { await model.follow() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refresh() }
        }
        // Two of the switches are `@AppStorage` inside the store, which tells nobody that it changed:
        // as `SettingsPage` does.
        .onReceive(
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
                .receive(on: DispatchQueue.main)
        ) { _ in
            SettingsStore.shared.objectWillChange.send()
        }
    }

    /// The key, where it closes this window (`WhatsNewOpener.closingKeys`).
    private func closing(_ key: KeyboardShortcut) -> KeyboardShortcut? {
        openedBy.closingKeys.contains(key) ? key : nil
    }

    /// A button takes one shortcut, and Done has Return. Invisible and hidden from VoiceOver, as the
    /// Dashboard's ⌘1 to ⌘5 and the island's ⌘R are.
    @ViewBuilder
    private var escCloses: some View {
        if let esc = closing(.cancelAction) {
            Button(WhatsNewCopy.doneButton, action: onDone)
                .keyboardShortcut(esc)
                .opacity(0)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func cardView(_ card: WhatsNewCard) -> some View {
        WhatsNewCardView(
            card: card,
            state: card.control.map { WhatsNewControlRules.state($0, facts) } ?? WhatsNewControlState(),
            isOn: card.control.flatMap { model.binding($0) },
            press: {
                if let control = card.control { Task { await model.press(control) } }
            }
        )
    }
}

/// A card: its title, a heading; its words, one element for VoiceOver; its control, the row it is in
/// Settings.
private struct WhatsNewCardView: View {
    let card: WhatsNewCard
    let state: WhatsNewControlState
    /// nil where the control is no switch.
    let isOn: Binding<Bool>?
    let press: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            words
            if let control = card.control, let shape = state.shape {
                row(control, shape)
            }
        }
    }

    /// Not a `SettingsRow`: that one's title is no heading, and each of its lines is an element.
    private var words: some View {
        VStack(alignment: .leading, spacing: SettingsRowRules.captionSpacing) {
            Text(card.title)
                // `OMFont` has no role of this size.
                .font(.system(size: SettingsRowRules.titleSize, weight: .semibold))
                .foregroundStyle(.om(.text))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: SettingsRowRules.captionSpacing) {
                SettingsCaptionText(caption: SettingsCaption(text: card.text, token: .secondary))
                if let note = state.note {
                    SettingsCaptionText(caption: note)
                }
                if let error = state.error {
                    SettingsErrorText(message: error)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WhatsNewCopy.spoken(card, note: state.note?.text, error: state.error))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SettingsRowRules.horizontalPadding)
        .padding(.top, SettingsRowRules.verticalPadding)
        // The control's row has the space above it.
        .padding(.bottom, state.shape == nil ? SettingsRowRules.verticalPadding : 0)
    }

    @ViewBuilder
    private func row(_ control: WhatsNewControl, _ shape: WhatsNewControlState.Shape) -> some View {
        switch shape {
        case .toggle:
            if let isOn {
                SettingsSwitchRow(
                    title: WhatsNewCopy.controlLabel(control), caption: WhatsNewCopy.controlPlace(control), isOn: isOn
                )
            }
        case .button(let title, let isBusy):
            SettingsRow(title: WhatsNewCopy.controlLabel(control), caption: WhatsNewCopy.controlPlace(control)) {
                Button(title) { press() }
                    .buttonStyle(.settings)
                    .disabled(isBusy)
            }
        }
    }
}

/// The window on screen. Titled, so it has the Dock icon and Cmd-Tab while it is open
/// (`ActivationPolicyRules`), and every way out of it is a close.
@MainActor
final class WhatsNewWindow: NSObject, WhatsNewWindowing, NSWindowDelegate {
    private let window: NSWindow
    private let openedBy: WhatsNewOpener
    private let onClose: @MainActor () -> Void
    private var hasComeUp = false

    init(releases: [WhatsNewRelease], openedBy: WhatsNewOpener, onClose: @escaping @MainActor () -> Void) {
        let cards = releases.flatMap(\.cards)
        let height = WhatsNewLayout.height(
            cards: cards.count, controls: cards.filter { $0.control != nil }.count,
            olderReleases: releases.count - 1, availableHeight: NSScreen.main?.visibleFrame.height
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: WhatsNewLayout.width, height: height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = WhatsNewCopy.windowTitle
        window.identifier = NSUserInterfaceItemIdentifier("whats-new")
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: WhatsNewView(releases: releases, openedBy: openedBy, height: height) { [weak window] in
                window?.close()
            }
        )
        window.center()
        self.window = window
        self.openedBy = openedBy
        self.onClose = onClose
        super.init()
        window.delegate = self
    }

    func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // The first time up, the keyboard goes to a control; the window takes it back
        // (`WhatsNewOpener.givesAControlTheKeyboard`). Tab still reaches every control.
        if !hasComeUp, !openedBy.givesAControlTheKeyboard { window.makeFirstResponder(nil) }
        hasComeUp = true
    }

    /// The controller lets go of this object here.
    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

extension WhatsNewWindowController {
    static let shared = WhatsNewWindowController(ports: .live)
}

extension WhatsNewWindowController.Ports {
    @MainActor static let live = WhatsNewWindowController.Ports(
        storedVersion: { SettingsStore.shared.whatsNewSeenVersion },
        store: { SettingsStore.shared.whatsNewSeenVersion = $0 },
        runningVersion: { AppVersion.running },
        releases: {
            WhatsNewRules.offered(WhatsNewContent.releases, keepAwakeIsOffered: KeepAwakeModel.shared.isShown)
        },
        makeWindow: { WhatsNewWindow(releases: $0, openedBy: $1, onClose: $2) }
    )
}
