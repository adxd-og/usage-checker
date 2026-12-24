import Foundation

/// A chart as VoiceOver reads it (spec 2026-12-23 UX pass § U6, S11): its name, what it comes to, and
/// its points for the chart details. A point is worded by the rule that words the chart's tooltip there.
struct ChartSpeech {
    struct Point: Equatable {
        let x: Date
        let y: Double
        let text: String
    }

    struct Series: Equatable {
        let name: String
        let points: [Point]
    }

    /// What the chart shows, over its details: "Cost per day, last 7 days".
    let title: String
    /// Its name on the page: its kind where the card's header has just said the title, else the title.
    let label: String
    /// What it comes to, without a figure the header has just said. Empty where there is none.
    let summary: String
    let domain: ClosedRange<Date>
    let valueTitle: String
    let valueRange: ClosedRange<Double>
    /// Lines through the points; bars otherwise.
    let isLine: Bool
    let dateText: (Date) -> String
    let valueText: (Double) -> String
    /// Built when VoiceOver asks for the details: a month of readings is a thousand sentences.
    let series: () -> [Series]

    /// From zero to the highest value, or to 1 where there is nothing: an axis needs a length.
    static func range(upTo values: [Double]) -> ClosedRange<Double> {
        let top = values.max() ?? 0
        return 0...(top > 0 ? top : 1)
    }
}
