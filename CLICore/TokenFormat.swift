import Foundation

/// Token counts as the UI prints them ("999", "10.0k", "1.5M", "2.5B"). One implementation,
/// because two views had drifted copies of it, and Limits later grew a third ("130 M"). Three
/// forms: a count ("10.0k"), an estimate ("130M") and a round figure on an axis ("200k").
///
/// In `CLICore/` rather than beside `TokenBreakdown`: `MCPSummary.sessions` prints
/// "41.2M tokens" and the `omelette` target compiles this folder but not
/// `UsageTracker/Core/TokenBreakdown.swift`, which reaches `ModelPricing` and from
/// there most of the app. Moving the six lines is what keeps the terminal and the
/// dashboard from growing a second spelling of the same number.
enum TokenFormat {
    /// The units, each from the count that rounds to 1.0 of it, so 999,999 is "1.0M" and never
    /// "1000.0k".
    private static let units: [(from: Double, scale: Double, letter: String)] = [
        (999_950_000, 1_000_000_000, "B"), (999_950, 1_000_000, "M"), (1_000, 1_000, "k"),
    ]

    static func formatTokens(_ n: Int) -> String {
        guard let unit = units.first(where: { Double(n) >= $0.from }) else { return "\(n)" }
        return tenths(Double(n), of: unit.scale) + unit.letter
    }

    /// An estimate, for a figure behind an "≈": "130M", "9.5M", "84k". Whole from ten of a unit, one
    /// decimal below, both measured after rounding ("10k" for 9,999), and a unit up where it would
    /// round to a thousand ("1.0M", not "1000k"). A dash for a figure no integer holds.
    static func estimate(_ count: Double) -> String {
        guard let whole = Int(exactly: count.rounded()) else { return "–" }
        guard let unit = units.first(where: { (count / $0.scale * 1_000).rounded() >= 1_000 }) else { return "\(whole)" }
        let tenths = (count / unit.scale * 10).rounded() / 10
        let isWhole = tenths >= 10
        return String(format: isWhole ? "%.0f" : "%.1f", isWhole ? (count / unit.scale).rounded() : tenths) + unit.letter
    }

    /// A round figure, a chart's tick or a threshold: "2.5B", "500M", "200k", without ".0".
    static func tick(_ value: Double) -> String {
        let unit = units.first { value >= $0.from }
        let figure = tenths(value, of: unit?.scale ?? 1)
        let short = figure.hasSuffix(".0") ? String(figure.dropLast(2)) : figure
        return short + (unit?.letter ?? "")
    }

    /// `count` in units of `scale` to one decimal, a half away from zero as every figure is: `%.1f`
    /// alone writes 1.25 as "1.2".
    private static func tenths(_ count: Double, of scale: Double) -> String {
        String(format: "%.1f", (count / scale * 10).rounded() / 10)
    }
}
