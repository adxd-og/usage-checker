import SwiftUI

/// A figure and its unit: "57%" → "57" and "%", "11m left" → "11m" and " left". The
/// 3.0 screens set the unit smaller and in secondary (`Main.dc.html`). In SharedUI
/// because the slim `OMRing` draws its centre figure with it.
enum OMFigure {
    /// Units a figure can end in. The unit keeps its leading space.
    static let units = [" left", "% used", "%"]

    struct Parts: Equatable, Sendable {
        let value: String
        let unit: String?
    }

    static func split(_ text: String) -> Parts {
        for unit in units where text.count > unit.count && text.hasSuffix(unit) {
            return Parts(value: String(text.dropLast(unit.count)), unit: unit)
        }
        return Parts(value: text, unit: nil)
    }
}

/// A 3.0 figure: SF Pro Rounded tabular digits in `token`, its unit (if any) smaller
/// and in secondary, on one baseline.
struct OMFigureText: View {
    let text: String
    let size: CGFloat
    let unitSize: CGFloat
    var weight: Font.Weight = .semibold
    var unitWeight: Font.Weight = .semibold
    var token: OMColorToken = .text
    @Environment(\.omFigureStrength) private var strength

    var body: some View {
        let parts = OMFigure.split(text)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(parts.value)
                .font(OMFont.numerals(size: size, weight: weight))
                .foregroundStyle(.om(token))
                // The value alone: its unit is in secondary, which dimmed cannot be read.
                .opacity(strength)
            if let unit = parts.unit {
                Text(unit)
                    .font(.system(size: unitSize, weight: unitWeight))
                    .foregroundStyle(.om(.secondary))
            }
        }
        .lineLimit(1)
    }
}

extension View {
    /// For a figure a row sets in the secondary ink: that ink while it is live, the text ink at
    /// `omFigureStrength` once it is dimmed (`OMDimming.secondaryFigure`).
    func omSecondaryFigure() -> some View {
        modifier(OMSecondaryFigure())
    }
}

private struct OMSecondaryFigure: ViewModifier {
    @Environment(\.omFigureStrength) private var strength

    func body(content: Content) -> some View {
        let ink = OMDimming.secondaryFigure(strength: strength)
        content
            .foregroundStyle(.om(ink.token))
            .opacity(ink.strength)
    }
}
