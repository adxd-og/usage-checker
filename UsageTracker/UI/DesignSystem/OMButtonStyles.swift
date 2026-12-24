import SwiftUI

/// Row buttons (Allow, Deny, Enable) and the footer's.
enum OMButtonSize: Sendable {
    case small, regular
}

/// The popover's buttons (`Main.dc.html`): one filled accent control per surface —
/// Allow — and everything else a capsule or a circle on the same control-track glass
/// the segmented control stands on (liquid-glass spec § Principles 1–2).
enum OMButtonRules {
    static let accentFill: OMColorToken = .accent
    static let accentLabel: OMColorToken = .onAccent
    /// The 1 px top light on the yolk fill (`inset 0 1px 0 rgba(255,255,255,0.45)`).
    static let accentHighlight = OMRGBA.white(0.45)
    static let capsuleSurface: OMGlassKind = .controlTrack
    static let capsuleLabel: OMColorToken = .text
    static let fontSize: CGFloat = 12.5
    static let iconSize: CGFloat = 15
    static let iconSpacing: CGFloat = 7

    static func height(_ size: OMButtonSize) -> CGFloat {
        size == .small ? 28 : 32
    }

    /// Allow 18, Deny 16; the footer's labelled button 12 before its icon.
    static func leadingPadding(_ size: OMButtonSize, accent: Bool) -> CGFloat {
        switch (size, accent) {
        case (_, true): 18
        case (.small, false): 16
        case (.regular, false): 12
        }
    }

    /// Allow 18, Deny 16; the footer's labelled button 14 after its title.
    static func trailingPadding(_ size: OMButtonSize, accent: Bool) -> CGFloat {
        switch (size, accent) {
        case (_, true): 18
        case (.small, false): 16
        case (.regular, false): 14
        }
    }

    // MARK: Hover

    /// The state layer over a button under the pointer, as macOS 26's own controls light
    /// up: white in dark, black in light, stronger while pressed. nil at rest and on a
    /// disabled button, which the pointer cannot use.
    static func hoverOverlay(isHovered: Bool, isPressed: Bool, isEnabled: Bool, scheme: ColorScheme) -> OMRGBA? {
        guard isEnabled, isHovered || isPressed else { return nil }
        if scheme == .dark {
            return .white(isPressed ? 0.14 : 0.08)
        }
        return .black(isPressed ? 0.10 : 0.05)
    }

    /// How long the highlight fades in and out. Under Reduce Motion it switches (`OMMotion`).
    static let hoverFade: Double = 0.12

    /// A link has no chrome: its highlight is a capsule this much past its words on each
    /// side, drawn over them so they do not move.
    static let linkHoverOutset = CGSize(width: 6, height: 3)

    /// A sidebar item or a segment lights up only while the pointer can still choose it:
    /// the selected one is already the raised pill, and a pointer over it has nothing to do.
    nonisolated static func showsHoverWhenSelectable(isSelected: Bool) -> Bool {
        !isSelected
    }
}

/// How large a small mark's click area is (spec 2026-12-23 UX pass § U6, S34).
enum OMHitTarget {
    static let minimum: CGFloat = 24

    /// How far past a mark of `side` points its area reaches on each side.
    static func outset(around side: CGFloat) -> CGSize {
        let reach = max(0, (minimum - side) / 2)
        return CGSize(width: reach, height: reach)
    }
}

extension View {
    /// Answers a click `outset` past its frame on each side, and takes no more room for it.
    func omHitOutset(_ outset: CGSize) -> some View {
        self
            .padding(.horizontal, outset.width)
            .padding(.vertical, outset.height)
            .contentShape(Rectangle())
            .padding(.horizontal, -outset.width)
            .padding(.vertical, -outset.height)
    }
}

/// The hover state layer (`OMButtonRules.hoverOverlay`) in `shape` over a button, `outset`
/// past its frame. Reads the pointer, the button's enabled state and the scheme itself, so
/// every style applies it with one line. `isActive` false keeps it off
/// whatever the pointer does (a selected item, `OMButtonRules.showsHoverWhenSelectable`)
/// without taking the modifier out, so the control keeps its view identity.
struct OMHoverHighlight<S: Shape>: ViewModifier {
    let shape: S
    let isPressed: Bool
    var outset: CGSize = .zero
    var isActive = true

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let overlay = isActive
            ? OMButtonRules.hoverOverlay(
                isHovered: isHovered, isPressed: isPressed, isEnabled: isEnabled, scheme: colorScheme
            )
            : nil
        content
            .overlay {
                shape
                    .fill(overlay?.color ?? .clear)
                    .padding(.horizontal, -outset.width)
                    .padding(.vertical, -outset.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .omAnimation(.easeOut(duration: OMButtonRules.hoverFade), value: overlay)
            }
            .onHover { isHovered = $0 }
    }
}

/// Allow: `Button("Allow") { … }.buttonStyle(.omAccent(.small))`.
struct OMAccentButtonStyle: ButtonStyle {
    let size: OMButtonSize

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: OMButtonRules.fontSize, weight: .semibold))
            .foregroundStyle(.om(OMButtonRules.accentLabel))
            .lineLimit(1)
            .padding(.leading, OMButtonRules.leadingPadding(size, accent: true))
            .padding(.trailing, OMButtonRules.trailingPadding(size, accent: true))
            .frame(height: OMButtonRules.height(size))
            .background {
                Capsule(style: .continuous).fill(.om(OMButtonRules.accentFill))
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: OMButtonRules.accentHighlight.color, location: 0),
                                .init(color: OMButtonRules.accentHighlight.withOpacity(0).color, location: 0.5),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule(style: .continuous))
            .modifier(OMHoverHighlight(shape: Capsule(style: .continuous), isPressed: configuration.isPressed))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Deny, Enable and the footer's Dashboard: `.buttonStyle(.omCapsule(.small))`. A
/// `Label` shows its icon and title 7 pt apart.
struct OMCapsuleButtonStyle: ButtonStyle {
    let size: OMButtonSize
    /// A height other than the size's own, for a capsule fitted to a shorter row (the island's
    /// strip on an external display, `IslandStripRules`); nil keeps `OMButtonRules.height(size)`.
    var height: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(OMButtonLabelStyle())
            .font(.system(size: OMButtonRules.fontSize, weight: .semibold))
            .foregroundStyle(.om(OMButtonRules.capsuleLabel))
            .lineLimit(1)
            .padding(.leading, OMButtonRules.leadingPadding(size, accent: false))
            .padding(.trailing, OMButtonRules.trailingPadding(size, accent: false))
            .frame(height: height ?? OMButtonRules.height(size))
            .omGlass(OMButtonRules.capsuleSurface, in: Capsule(style: .continuous))
            .contentShape(Capsule(style: .continuous))
            .modifier(OMHoverHighlight(shape: Capsule(style: .continuous), isPressed: configuration.isPressed))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// The footer's icon buttons: a 32 pt circle on the same glass. The label is a `Label`
/// so VoiceOver reads its title while only the icon shows.
struct OMCircleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: OMButtonRules.iconSize))
            .foregroundStyle(.om(OMButtonRules.capsuleLabel))
            .frame(width: OMButtonRules.height(.regular), height: OMButtonRules.height(.regular))
            .omGlass(OMButtonRules.capsuleSurface, in: Circle())
            .contentShape(Circle())
            .modifier(OMHoverHighlight(shape: Circle(), isPressed: configuration.isPressed))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// An icon with no chrome of its own, sized by its label (the agent row's 16 pt disclosure
/// chevron): lit under the pointer in a circle at that frame. `.buttonStyle(.omBareIcon)`.
struct OMBareIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(OMHoverHighlight(shape: Circle(), isPressed: configuration.isPressed))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

private struct OMButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: OMButtonRules.iconSpacing) {
            configuration.icon
                .font(.system(size: OMButtonRules.iconSize))
            configuration.title
        }
    }
}

extension ButtonStyle where Self == OMAccentButtonStyle {
    static func omAccent(_ size: OMButtonSize) -> OMAccentButtonStyle { OMAccentButtonStyle(size: size) }
}

extension ButtonStyle where Self == OMCapsuleButtonStyle {
    static func omCapsule(_ size: OMButtonSize, height: CGFloat? = nil) -> OMCapsuleButtonStyle {
        OMCapsuleButtonStyle(size: size, height: height)
    }
}

extension ButtonStyle where Self == OMCircleButtonStyle {
    static var omCircle: OMCircleButtonStyle { OMCircleButtonStyle() }
}

extension ButtonStyle where Self == OMBareIconButtonStyle {
    static var omBareIcon: OMBareIconButtonStyle { OMBareIconButtonStyle() }
}

#Preview("Buttons") {
    HStack(spacing: 8) {
        Button("Allow") {}.buttonStyle(.omAccent(.small))
        Button("Deny") {}.buttonStyle(.omCapsule(.small))
        Button {} label: { Label("Dashboard", systemImage: "sidebar.left") }.buttonStyle(.omCapsule(.regular))
        Button {} label: { Label("Settings", systemImage: "slider.horizontal.3") }.buttonStyle(.omCircle)
    }
    .padding()
    .background(OMWindowBackground())
}
