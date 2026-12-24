import SwiftUI

/// Settings › Notifications' words (`Settings-Notifications(-Light).dc.html`). The 2.x
/// captions the mockup cut to one line are kept as hover help.
enum NotificationsSettingsCopy {
    struct LeadOption: Equatable, Hashable, Sendable {
        let minutes: Int
        let label: String
    }

    static let limitsHeader = "Limits"
    static let limitsTitle = "Notify when limits get close"
    static let firstWarningTitle = "First warning"
    static let finalWarningTitle = "Final warning"
    static let limitsFooter = "One notification per window when it crosses a threshold."
    static let providerProblemsTitle = "Provider problems"
    static let providerProblemsCaption =
        "Once, when a sign-in expires or a provider can't be read: its limits are not being watched."

    static let timingHeader = "Timing"
    static let paceTitle = "Warn when a limit is burning fast"
    static let paceCaption = "Only when you'd hit the limit before the window resets."
    static let paceHelp = "Fires only when you'd hit the limit before the window resets — a pace that resets in time isn't a problem. A session window is judged by its last half hour, a weekly limit by its average pace, once it is a day old and half used."
    static let leadTitle = "Warn this far ahead"
    static let leadCaption = "For a session window. A weekly limit warns once it would run out more than 12 hours before it resets."
    static let leadOptions: [LeadOption] = [
        LeadOption(minutes: 15, label: "15 min"),
        LeadOption(minutes: 30, label: "30 min"),
        LeadOption(minutes: 45, label: "45 min"),
        LeadOption(minutes: 60, label: "1 hour"),
    ]
    static let resetTitle = "Tell me when a limit is about to reset or is back"
    static let resetHelp = "Fires in the last 15 minutes of a session window you're already pressed against. A limit that ran out says once that it is back instead; a week for one model alone is named among what still stands."

    static let unusedTitle = "Tell me when a week ends mostly unused"
    static let unusedCaption = "Once, in the last day before a weekly limit resets with more than half of it left."

    static let agentsHeader = "Agents"
    static let needsYouTitle = "When an agent needs you"
    static let needsYouHelp = "\"Needs you\" fires when an agent stops for a permission decision — that one ignores quiet hours by default, because an agent that waits all night has wasted the night. The same switch, and the same way through quiet hours, covers a turn that stopped on an error and a usage limit that is back while Claude Code waits for Enter."
    static let bypassQuietTitle = "Even during quiet hours"
    static let doneTitle = "When an agent finishes a turn"
    static let doneHelp = "Finished-turn alerts fire on every reply, so they start off."

    static let quietHeader = "Quiet hours and summary"
    static let quietTitle = "Silence notifications at night"
    static let quietHelp =
        "Limit warnings, timing alerts, provider problems and the daily summary wait until quiet hours end "
        + "and are sent then if they still apply; agent alerts are dropped, except \"needs you\" while "
        + "\"Even during quiet hours\" is on."
    static let quietFromTitle = "From"
    static let quietTo = "to"
    static let quietFromLabel = "Quiet hours from"
    static let quietToLabel = "Quiet hours to"

    static let hours = Array(0..<24)

    /// "09:00", or "9:00 AM" on a 12-hour clock: Insights' own spelling of an hour.
    static func hour(_ hour: Int, calendar: Calendar = .current, locale: Locale = .current) -> String {
        InsightsCopy.hour(hour, calendar: calendar, locale: locale)
    }

    static let dailySummaryTitle = "Daily summary"
    static let dailySummaryHourLabel = "Daily summary at"

    /// What quiet hours do to the summary's hour; nil when they leave it alone.
    static func dailySummaryNote(
        hour: Int, quietEnabled: Bool, quietStart: Int, quietEnd: Int,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> SettingsCaption? {
        guard let arrival = UsageNotifier.dailySummaryArrival(
            hour: hour, quietEnabled: quietEnabled, quietStart: quietStart, quietEnd: quietEnd
        ) else {
            return SettingsCaption(text: "Quiet hours cover the rest of the day, so it never arrives.", token: .warning)
        }
        guard arrival != hour else { return nil }
        let until = self.hour(arrival, calendar: calendar, locale: locale)
        return SettingsCaption(text: "Quiet hours hold it until \(until).", token: .secondary)
    }

    /// What the button in that row does.
    enum AccessAction: Equatable, Sendable {
        case openSystemSettings
        /// Raise macOS's own question, which it asks once.
        case ask
    }

    /// The row at the top while macOS stands between the switches below and the user (spec
    /// 2026-12-23 UX pass § U3, O4).
    struct AccessWarning: Equatable, Sendable {
        let title: String
        let caption: String
        let action: AccessAction
    }

    static let openSystemSettingsButton = "Open System Settings"
    static let askButton = "Allow notifications"

    static func accessButton(_ action: AccessAction) -> String {
        switch action {
        case .openSystemSettings: return openSystemSettingsButton
        case .ask: return askButton
        }
    }

    static func accessWarning(_ access: NotificationAccess) -> AccessWarning? {
        switch access {
        case .denied:
            return AccessWarning(
                title: "macOS blocks Brioche's notifications",
                caption: "Nothing on this page is shown until macOS lets Brioche show it.",
                action: .openSystemSettings
            )
        case .quiet:
            return AccessWarning(
                title: "macOS delivers Brioche's notifications silently",
                caption: "They land in Notification Centre without a banner.",
                action: .openSystemSettings
            )
        case .notAsked:
            return AccessWarning(
                title: "macOS has not been asked about Brioche's notifications",
                caption: "Nothing on this page arrives until you allow them.",
                action: .ask
            )
        case .allowed:
            return nil
        }
    }
}

/// Settings › Notifications: 2.x Notifications, plus the agent alerts from 2.x Agents ›
/// Alerts. A row that only matters while its switch is on still appears only then.
struct NotificationsSettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared

    /// Read when the page shows and when Brioche comes back from System Settings; nil before.
    @State private var access: NotificationAccess?

    var body: some View {
        SettingsPage(tab: .notifications) {
            if let warning = access.flatMap(NotificationsSettingsCopy.accessWarning) {
                accessRow(warning)
            }
            limits
            providerProblems
            if LimitAlertSettings(settings).offersTiming { timing }
            agents
            quietHours
        }
        .task { access = await NotificationAccessClient.live.read() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { access = await NotificationAccessClient.live.read() }
        }
    }

    private func accessRow(_ warning: NotificationsSettingsCopy.AccessWarning) -> some View {
        SettingsSection {
            SettingsRow(title: warning.title, note: SettingsCaption(text: warning.caption, token: .warning)) {
                Button(NotificationsSettingsCopy.accessButton(warning.action)) { act(warning.action) }
                    .buttonStyle(.settings)
            }
        }
    }

    private func act(_ action: NotificationsSettingsCopy.AccessAction) {
        switch action {
        case .openSystemSettings:
            SystemNotificationSettings.open()
        case .ask:
            Task {
                await NotificationAccessClient.live.request()
                access = await NotificationAccessClient.live.read()
            }
        }
    }

    private var limits: some View {
        SettingsSection(
            header: NotificationsSettingsCopy.limitsHeader,
            footer: settings.notificationsEnabled ? NotificationsSettingsCopy.limitsFooter : nil
        ) {
            SettingsSwitchRow(title: NotificationsSettingsCopy.limitsTitle, isOn: $settings.notificationsEnabled)
            if settings.notificationsEnabled {
                SettingsRow(title: NotificationsSettingsCopy.firstWarningTitle) {
                    SettingsStepper(
                        label: NotificationsSettingsCopy.firstWarningTitle,
                        value: Binding(get: { settings.firstWarning }, set: { settings.threshold80 = $0 }),
                        range: WarningThresholds.firstRange(final: settings.finalWarning),
                        step: WarningThresholds.firstStep
                    )
                }
                SettingsRow(title: NotificationsSettingsCopy.finalWarningTitle) {
                    SettingsStepper(
                        label: NotificationsSettingsCopy.finalWarningTitle,
                        value: Binding(get: { settings.finalWarning }, set: { settings.threshold95 = $0 }),
                        range: WarningThresholds.finalRange(first: settings.firstWarning),
                        step: WarningThresholds.finalStep
                    )
                }
            }
        }
    }

    private var providerProblems: some View {
        SettingsSection {
            SettingsSwitchRow(
                title: NotificationsSettingsCopy.providerProblemsTitle,
                caption: NotificationsSettingsCopy.providerProblemsCaption,
                isOn: $settings.providerProblemsEnabled
            )
        }
    }

    private var timing: some View {
        SettingsSection(header: NotificationsSettingsCopy.timingHeader) {
            SettingsSwitchRow(
                title: NotificationsSettingsCopy.paceTitle,
                caption: NotificationsSettingsCopy.paceCaption,
                help: NotificationsSettingsCopy.paceHelp,
                isOn: $settings.paceAlertsEnabled
            )
            if settings.paceAlertsEnabled {
                SettingsRow(title: NotificationsSettingsCopy.leadTitle, caption: NotificationsSettingsCopy.leadCaption) {
                    Picker(NotificationsSettingsCopy.leadTitle, selection: $settings.paceAlertLeadMinutes) {
                        ForEach(NotificationsSettingsCopy.leadOptions, id: \.minutes) { option in
                            Text(option.label).tag(option.minutes)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingsSwitchRow(
                title: NotificationsSettingsCopy.resetTitle,
                help: NotificationsSettingsCopy.resetHelp,
                isOn: $settings.resetAlertsEnabled
            )
            SettingsSwitchRow(
                title: NotificationsSettingsCopy.unusedTitle,
                caption: NotificationsSettingsCopy.unusedCaption,
                isOn: $settings.unusedWeekAlertsEnabled
            )
        }
    }

    private var agents: some View {
        SettingsSection(header: NotificationsSettingsCopy.agentsHeader) {
            SettingsSwitchRow(
                title: NotificationsSettingsCopy.needsYouTitle,
                help: NotificationsSettingsCopy.needsYouHelp,
                isOn: $settings.agentsNotifyNeedsYou
            )
            if settings.agentsNotifyNeedsYou {
                SettingsSwitchRow(
                    title: NotificationsSettingsCopy.bypassQuietTitle,
                    isOn: $settings.agentsNeedsYouBypassQuietHours
                )
            }
            SettingsSwitchRow(
                title: NotificationsSettingsCopy.doneTitle,
                help: NotificationsSettingsCopy.doneHelp,
                isOn: $settings.agentsNotifyDone
            )
        }
    }

    private var quietHours: some View {
        SettingsSection(header: NotificationsSettingsCopy.quietHeader) {
            SettingsSwitchRow(
                title: NotificationsSettingsCopy.quietTitle,
                help: NotificationsSettingsCopy.quietHelp,
                isOn: $settings.quietHoursEnabled
            )
            if settings.quietHoursEnabled {
                SettingsRow(title: NotificationsSettingsCopy.quietFromTitle) {
                    hourPicker(NotificationsSettingsCopy.quietFromLabel, selection: $settings.quietHoursStart)
                    Text(NotificationsSettingsCopy.quietTo)
                        .font(.system(size: SettingsRowRules.valueSize))
                        .foregroundStyle(.om(.secondary))
                    hourPicker(NotificationsSettingsCopy.quietToLabel, selection: $settings.quietHoursEnd)
                }
            }
            SettingsRow(
                title: NotificationsSettingsCopy.dailySummaryTitle,
                note: settings.dailySummaryEnabled
                    ? NotificationsSettingsCopy.dailySummaryNote(
                        hour: settings.summaryHour, quietEnabled: settings.quietHoursEnabled,
                        quietStart: settings.quietHoursStart, quietEnd: settings.quietHoursEnd
                    )
                    : nil
            ) {
                if settings.dailySummaryEnabled {
                    hourPicker(
                        NotificationsSettingsCopy.dailySummaryHourLabel,
                        selection: Binding(get: { settings.summaryHour }, set: { settings.dailySummaryHour = $0 })
                    )
                }
                SettingsSwitch(label: NotificationsSettingsCopy.dailySummaryTitle, isOn: $settings.dailySummaryEnabled)
            }
        }
    }

    private func hourPicker(_ label: String, selection: Binding<Int>) -> some View {
        Picker(label, selection: selection) {
            ForEach(NotificationsSettingsCopy.hours, id: \.self) { hour in
                Text(NotificationsSettingsCopy.hour(hour)).tag(hour)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }
}
