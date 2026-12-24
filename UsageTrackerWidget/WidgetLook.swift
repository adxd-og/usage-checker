import SwiftUI

/// Every text the widget draws, by what the text is: its size (spec 2026-12-23 UX pass § U4:
/// none under 10 pt) and its colour. Nothing in the widget grows with the system's text size, so
/// the floor is all the help a reader gets. Not in the views, because the extension is its own
/// module: the app compiles this file too, and that is where the tests reach it.
enum WidgetText: CaseIterable {
    /// Inside the small widget's ring: the provider, its percent or its dollars, the window.
    case smallName, smallPercent, smallSpend, smallWindow
    case headerName, headerPlan
    /// A window's row. The compact ones are the All providers widget's.
    case windowLabel, compactWindowLabel, windowFigure, compactWindowFigure
    case spend, compactSpend
    /// A row's reset, the "Updated …" line.
    case note
    /// A widget with no numbers: the provider's name, the line under it, a line alone.
    case messageName, messageBody, messageAlone

    static let floor: CGFloat = 10
    /// How far the small widget's headline may shrink to fit its ring.
    static let headlineScale: CGFloat = 0.6

    var size: CGFloat {
        switch self {
        case .smallPercent: 34
        case .smallSpend: 20
        case .headerName: 13
        case .windowFigure, .spend, .messageName, .messageAlone: 12
        case .headerPlan, .windowLabel, .compactWindowFigure: 11
        case .smallName, .smallWindow, .compactWindowLabel, .compactSpend, .note, .messageBody: Self.floor
        }
    }

    var ink: WidgetInk {
        switch self {
        case .smallPercent, .smallSpend, .headerName, .windowFigure, .compactWindowFigure, .messageName:
            .primary
        case .smallName, .smallWindow, .headerPlan, .windowLabel, .compactWindowLabel, .spend, .compactSpend,
             .note, .messageBody, .messageAlone:
            .secondary
        }
    }

    /// The lines that are numbers. Only these give way when the numbers are old, with the ring and
    /// the bars; the words that say so stay at full strength.
    var isFigure: Bool {
        switch self {
        case .smallPercent, .smallSpend, .windowFigure, .compactWindowFigure, .spend, .compactSpend:
            true
        case .smallName, .smallWindow, .headerName, .headerPlan, .windowLabel, .compactWindowLabel, .note,
             .messageName, .messageBody, .messageAlone:
            false
        }
    }

    func opacity(dimmed: Bool) -> Double {
        isFigure ? WidgetLook.figureOpacity(dimmed: dimmed) : 1
    }

    /// The colour, live or old. Dollars in the secondary ink take the text ink once they are old:
    /// dimmed, secondary is 2.6:1 on a light ground (`OMDimming.secondaryFigure`).
    func ink(dimmed: Bool) -> WidgetInk {
        isFigure && ink == .secondary && dimmed ? .text : ink
    }
}

/// The widget's text colours.
enum WidgetInk: Equatable, Sendable {
    case primary, secondary
    /// The app's text ink: an old figure's, where its live one is secondary.
    case text

    static let textToken: OMColorToken = OMDimming.secondaryFigure(strength: OMDimming.lastKnown).token

    /// The app's secondary and not the system's: at 10 pt on a light ground the system's is
    /// 3.9:1, this one 4.9:1 (`WidgetLookTests` holds it to 4.5:1).
    static let secondaryToken: OMColorToken = .secondary

    var style: AnyShapeStyle {
        switch self {
        case .primary: AnyShapeStyle(HierarchicalShapeStyle.primary)
        case .secondary: AnyShapeStyle(OMColor(Self.secondaryToken))
        case .text: AnyShapeStyle(OMColor(Self.textToken))
        }
    }
}

extension View {
    /// A line's colour, and its dimming where its number is old, from their rules: a view that
    /// picked its own would pass every test.
    func widgetInk(_ text: WidgetText, dimmed: Bool = false) -> some View {
        foregroundStyle(text.ink(dimmed: dimmed).style)
            .opacity(text.opacity(dimmed: dimmed))
    }
}

/// The widget's other measures.
enum WidgetLook {
    /// A figure's, a ring's or a bar's: the app's own dimming. Never a container's: the words
    /// inside would go with it.
    static func figureOpacity(dimmed: Bool) -> Double {
        OMDimming.strength(dimmed: dimmed)
    }

    /// Between the three lines inside the small widget's ring.
    static let smallStackSpacing: CGFloat = 0
    /// The widest a window's name may be inside that ring: a point clear of the stroke on each
    /// side, on the line the name stands on. "Current session" fits; a longer name is cut.
    static let smallWindowWidth: CGFloat = 78
    /// How far that ring is drawn past the frame SwiftUI lays out: half its stroke, which is
    /// centred on the frame's edge. Padded round it, so the line below is measured from the stroke.
    static let smallRingOverhang: CGFloat = 5
    /// Between the stroke and the line under it.
    static let smallNoteGap: CGFloat = 2
    /// A window's name gives way to the note beside it down to this width, and no further: past
    /// it the note loses words instead (`WidgetNote`).
    static let labelFloor: CGFloat = 60
}
