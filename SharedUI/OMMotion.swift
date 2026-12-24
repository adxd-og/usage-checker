import SwiftUI

/// The app's one way to ease a change (spec 2026-12-23 UX pass § U6, S23): under Reduce Motion the
/// change is there at once. No view calls `.animation(_:value:)` or `withAnimation` itself. Two
/// motions have rules of their own that ask the same setting: the island's fades
/// (`IslandMotion.style`) and the pet (`PetAnimationGate`).
enum OMMotion {
    /// What runs for `wanted`: nothing under Reduce Motion.
    static func animation(_ wanted: Animation?, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : wanted
    }

    /// A write whose effect reaches past the view that makes it: a segment's choice redraws a page,
    /// a fold moves the island's height. Everywhere else the drawing view says `omAnimation`.
    @MainActor
    static func write(_ wanted: Animation?, reduceMotion: Bool, _ change: () -> Void) {
        withAnimation(animation(wanted, reduceMotion: reduceMotion)) { change() }
    }
}

extension View {
    /// `animation(_:value:)`, but nothing under Reduce Motion.
    func omAnimation<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
        modifier(OMAnimation(animation: animation, value: value))
    }
}

private struct OMAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation?
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(OMMotion.animation(animation, reduceMotion: reduceMotion), value: value)
    }
}
