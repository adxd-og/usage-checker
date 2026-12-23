import Foundation

/// The one place a dollar figure is written (spec 2026-12-23 UX pass § U5, S33): "$1,234.50",
/// en-US whatever the Mac's region, because the figures are US-dollar list prices and a Mac set
/// to Germany read "1.234,50 $" on one card and "$1234.50" on the next.
///
/// Each function is a surface's own rounding; none of them decides the region or the separator.
/// In `CLICore/` because the app, `brioche` and the MCP server's text print dollars.
enum MoneyCopy {
    /// The region every dollar figure is written for. To follow the Mac's instead, this is the
    /// line to change.
    static let locale = Locale(identifier: "en_US")
    /// From here on a figure is whole dollars: "$12,885".
    static let wholeFrom: Double = 10_000

    /// "$1,234.50", "$0.42", "$12,885": what something cost.
    static func cents(_ dollars: Double) -> String {
        figure(dollars, digits: reaches(wholeFrom, dollars) ? 0 : 2)
    }

    /// "$250": a figure where cents would be noise.
    static func whole(_ dollars: Double) -> String {
        figure(dollars, digits: 0)
    }

    /// "$500", "$99.50": an amount somebody chose, a limit or a budget. Cents only when it has them.
    static func chosen(_ dollars: Double) -> String {
        dollars == dollars.rounded() ? whole(dollars) : cents(dollars)
    }

    /// "$1,358", "$62", "$6.20": for a bar's label or a row with little room. Whole from ten
    /// dollars; cents below, where a whole dollar would hide the figure.
    static func short(_ dollars: Double) -> String {
        figure(dollars, digits: reaches(10, dollars) ? 0 : 2)
    }

    /// "$31.7", "$412", "$1,234": the menu bar's pill.
    static func pill(_ dollars: Double) -> String {
        figure(dollars, digits: reaches(100, dollars, step: 0.1) ? 0 : 1)
    }

    /// "32 dollars", for VoiceOver.
    static func spoken(_ dollars: Double) -> String {
        guard isAmount(dollars) else { return "– dollars" }
        let count = dollars.rounded()
        let digits = count.formatted(.number.precision(.fractionLength(0)).locale(locale))
        return count == 1 ? "\(digits) dollar" : "\(digits) dollars"
    }

    /// A half goes away from zero, as `PercentDisplay`'s does; the format alone rounds it to even.
    private static func figure(_ dollars: Double, digits: Int) -> String {
        guard isAmount(dollars) else { return "$–" }
        return dollars.formatted(
            .currency(code: "USD").precision(.fractionLength(digits))
                .rounded(rule: .toNearestOrAwayFromZero).locale(locale)
        )
    }

    /// Whether a figure reads `limit` or more once it is rounded to its `step`, a cent or a dime:
    /// 9,999.995 is ten thousand dollars, and never "$10,000.00".
    private static func reaches(_ limit: Double, _ dollars: Double, step: Double = 0.01) -> Bool {
        abs(dollars) >= limit - step / 2
    }

    /// A division by what a server sent can give a figure that is no money: it reads as a dash.
    private static func isAmount(_ dollars: Double) -> Bool {
        dollars.isFinite && abs(dollars) < 1_000_000_000_000_000
    }
}
