import SwiftUI

/// Settings › Menu bar's words and rules (`Settings-Menubar(-Light).dc.html`).
enum MenuBarSettingsCopy {
    static let iconHeader = "Menu bar icon"
    static let showInMenuBarTitle = "Show in menu bar"

    /// Under the switch while the icon is not in the menu bar: why what follows is dimmed.
    static func offNote(itemShown: Bool) -> String? {
        itemShown ? nil : "Turn it on to use the dimmed settings below."
    }

    static let numbersHeader = "Numbers"
    static let percentageTitle = "Show the percentage"
    static let providersHeader = "Providers in the menu bar"
    static let providersFooter = "Hidden providers stay in the island, widgets and notifications. The last one can't be hidden."
    static let providersEmpty = "Providers appear here once they report usage."
    static let agentsHeader = "Agents"
    static let agentsTitle = "Show agents in the menu bar"
    /// The agents' CPU scale (spec 2026-11-19 agent resources, Decision 2).
    static let cpuScaleTitle = "CPU figures"
    static let cpuScaleCaption = "In the island and the Agents tab. Per core: one busy core is 100%, as in Activity Monitor. Whole Mac: all cores together are 100%."
    /// The mockup's 20 pt logo box.
    static let logoBox: CGFloat = 20
    static let logoGlyph: CGFloat = 15

    /// VoiceOver's name for a provider's switch, 2.x's toggle title.
    static func switchLabel(_ name: String) -> String {
        "Show \(name)"
    }

    /// Providers that can take a place in the menu bar: those with a window or spend to show.
    static func candidates(_ services: [ServiceSnapshot]) -> [ServiceSnapshot] {
        services.filter { !$0.buckets.isEmpty || $0.weekCost != nil }
    }

    /// Whether `serviceID`'s switch may be turned off. Hiding the last visible provider
    /// left the menu bar with an empty glyph and no way back but this screen.
    static func canHide(_ serviceID: String, candidates: [ServiceSnapshot], hidden: Set<String>) -> Bool {
        let shown = candidates.filter { !hidden.contains($0.id) }
        return !(shown.count == 1 && shown.first?.id == serviceID)
    }

    static func logo(for service: ServiceSnapshot) -> SettingsLogo {
        SettingsLogo(serviceID: service.id, sfFallback: service.icon, boxSize: logoBox, glyphSize: logoGlyph)
    }
}

/// Settings › Menu bar: 2.x General's Menu bar and Percentages sections, and the agents
/// pill from 2.x Agents › Alerts.
struct MenuBarSettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var state = AppState.shared
    /// Whether a display shows the island, a notch or a virtual one: Show in menu bar's value,
    /// whether it moves, and its caption follow it (notch-island spec 2026-10-29 § 3.7; spec
    /// 2026-11-03 § Status item). The island keeps the answer current; the view lists no windows
    /// itself (spec 2026-11-10 § A).
    @ObservedObject private var presence = IslandDisplayPresence.shared

    private var itemShown: Bool {
        StatusItemVisibilityRules.isShown(
            setting: settings.showInMenuBar, islandDisplayAttached: presence.islandDisplayAttached
        )
    }

    var body: some View {
        SettingsPage(tab: .menuBar) {
            icon
            numbers.modifier(NeedsMenuBarIcon(isShown: itemShown))
            providers.modifier(NeedsMenuBarIcon(isShown: itemShown))
            agents
        }
    }

    /// Off by default while a display shows the island, on and held while none is (spec 2026-10-29
    /// ruling R15). `StatusBarController` adds or removes the item at once.
    private var icon: some View {
        SettingsSection(
            header: MenuBarSettingsCopy.iconHeader,
            note: MenuBarSettingsCopy.offNote(itemShown: itemShown).map { SettingsCaption(text: $0, token: .secondary) }
        ) {
            SettingsSwitchRow(
                title: MenuBarSettingsCopy.showInMenuBarTitle,
                caption: StatusItemVisibilityRules.caption(islandDisplayAttached: presence.islandDisplayAttached),
                isOn: Binding(get: { itemShown }, set: { settings.showInMenuBar = $0 })
            )
            .disabled(!StatusItemVisibilityRules.switchEnabled(islandDisplayAttached: presence.islandDisplayAttached))
        }
    }

    private var numbers: some View {
        SettingsSection(header: MenuBarSettingsCopy.numbersHeader) {
            SettingsRow(title: MenuBarSettingsCopy.percentageTitle) {
                Picker(MenuBarSettingsCopy.percentageTitle, selection: $settings.menuBarNumberMode) {
                    ForEach(MenuBarNumberMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private var providers: some View {
        let candidates = MenuBarSettingsCopy.candidates(state.snapshot.services)
        return SettingsSection(
            header: MenuBarSettingsCopy.providersHeader,
            footer: candidates.isEmpty ? nil : MenuBarSettingsCopy.providersFooter
        ) {
            if candidates.isEmpty {
                SettingsRow(title: MenuBarSettingsCopy.providersEmpty) {
                    EmptyView()
                }
            } else {
                ForEach(candidates) { service in
                    SettingsRow(title: service.displayName, logo: MenuBarSettingsCopy.logo(for: service)) {
                        SettingsSwitch(
                            label: MenuBarSettingsCopy.switchLabel(service.displayName),
                            isOn: Binding(
                                get: { settings.isShownInMenuBar(service.id) },
                                set: { settings.setShownInMenuBar(service.id, $0) }
                            )
                        )
                        .disabled(!MenuBarSettingsCopy.canHide(
                            service.id, candidates: candidates, hidden: settings.menuBarHiddenServices
                        ))
                    }
                }
            }
        }
    }

    private var agents: some View {
        SettingsSection(header: MenuBarSettingsCopy.agentsHeader) {
            SettingsSwitchRow(title: MenuBarSettingsCopy.agentsTitle, isOn: $settings.agentsShowInMenuBar)
                .modifier(NeedsMenuBarIcon(isShown: itemShown))
            // What the island and the Agents tab print a session's CPU on; status.json stays per
            // core (spec 2026-11-19 agent resources, Decision 2).
            SettingsRow(title: MenuBarSettingsCopy.cpuScaleTitle, caption: MenuBarSettingsCopy.cpuScaleCaption) {
                Picker(MenuBarSettingsCopy.cpuScaleTitle, selection: $settings.agentsCPUScale) {
                    ForEach(AgentCPUScale.allCases) { scale in
                        Text(scale.displayName).tag(scale)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
        }
    }
}

/// What only the menu bar icon shows: dimmed and still while the icon is not there.
private struct NeedsMenuBarIcon: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        content
            .disabled(!isShown)
            .opacity(isShown ? 1 : SettingsRowRules.disabledOpacity)
    }
}
