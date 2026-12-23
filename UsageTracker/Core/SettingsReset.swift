import Foundation

/// What Reset all settings puts back, as its dialog names it (spec 2026-12-23 UX pass § U3, O15).
/// A setting added to `SettingsStore` belongs to one of these, or adds one.
enum SettingsResetCategory: String, CaseIterable, Sendable {
    case providers = "which providers are tracked"
    case refresh = "the refresh interval"
    case menuBar = "the menu bar"
    case figures = "how percentages and CPU are shown"
    case island = "the island on displays without a notch"
    case pet = "the pet and the ears"
    case alerts = "every alert with its thresholds and quiet hours"
    case permissions = "answering permission requests"
    case keepAwake = "keep awake's switches and last duration"
    case api = "the weekly budget with the Admin API preference and the beta flag"
    case dashboard = "the Dashboard's provider with the Limits tab's window and grouping"
    case tour = "the welcome tour and the offer to install the hooks"
}
