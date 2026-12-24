import SwiftUI

/// How strong a number that is no longer current is drawn, on every surface: the tile, the
/// provider's page, the menu bar, the floating window, the Overview and the widget (spec 2026-12-23
/// UX pass § U6, S4). Rings, bars and figures take it; words never do, because a caption dimmed this
/// way cannot be read.
enum OMDimming {
    /// The text colour at this strength is 4.8:1 or better on every ground, where at the 0.55 of
    /// the 3.0 mockups it was 3.8:1 on a light card (`OMContrastTests`).
    static let lastKnown: Double = 0.65

    static func strength(dimmed: Bool) -> Double {
        dimmed ? lastKnown : 1
    }
}

extension EnvironmentValues {
    /// How strong `OMRing`, `BarSegment` and an `OMFigureText`'s value are drawn inside a view.
    @Entry var omFigureStrength: Double = 1
}

extension View {
    /// Draws the rings, the bars and the figures inside this strong and leaves the words alone. Not
    /// `.opacity`, which would take the captions with it.
    func omFigureStrength(_ strength: Double) -> some View {
        environment(\.omFigureStrength, strength)
    }
}
