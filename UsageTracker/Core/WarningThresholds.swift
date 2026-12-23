/// The two limit warnings and the order they stand in, in used percent (spec 2026-12-23 UX pass
/// § U2, O32): the first is always below the final one. Crossed, the first never came.
enum WarningThresholds {
    static let firstBounds = 50...90
    static let firstStep = 5
    static let finalBounds = 80...99
    static let finalStep = 1

    /// Where the first warning can stand while the final one is at `final`: up to the last step
    /// below it.
    static func firstRange(final: Int) -> ClosedRange<Int> {
        let lastBelow = (final - 1) / firstStep * firstStep
        return firstBounds.lowerBound...min(firstBounds.upperBound, max(firstBounds.lowerBound, lastBelow))
    }

    /// Where the final warning can stand while the first one is at `first`.
    static func finalRange(first: Int) -> ClosedRange<Int> {
        min(finalBounds.upperBound, max(finalBounds.lowerBound, first + 1))...finalBounds.upperBound
    }

    /// The final warning in force: the stored number, read into the bounds. The stepper stores no
    /// other; `defaults write` can.
    static func final(stored: Int) -> Int {
        min(finalBounds.upperBound, max(finalBounds.lowerBound, stored))
    }

    /// The first warning in force: the stored number, read into its bounds and below the final one in
    /// force. A pair stored crossed lowers the first: the final one is where "near the limit" starts
    /// everywhere else.
    static func first(stored: Int, final: Int) -> Int {
        let range = firstRange(final: Self.final(stored: final))
        return min(range.upperBound, max(range.lowerBound, stored))
    }
}
