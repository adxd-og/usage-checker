import AppKit
import SwiftUI

extension View {
    /// The yolk focus ring for one button that switched the system's off: along `shape`, `outset`
    /// past this view's edge, and only while the focus came from the keyboard, as on the segmented
    /// control and the sidebars (`OMFocusRing.isVisible`).
    func omFocusRing<S: InsettableShape>(_ shape: S, isFocused: Bool, outset: CGFloat = 0) -> some View {
        modifier(OMFocusRingOverlay(shape: shape, isFocused: isFocused, outset: outset))
    }
}

private struct OMFocusRingOverlay<S: InsettableShape>: ViewModifier {
    let shape: S
    let isFocused: Bool
    let outset: CGFloat
    /// Whether a key press moved the focus here. A click leaves no ring, and takes away one that a
    /// key press left.
    @State private var keyboardNavigation = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if OMFocusRing.isVisible(isFocused: isFocused, keyboardNavigation: keyboardNavigation) {
                    shape
                        .strokeBorder(.om(.focusRing), lineWidth: OMFocusRing.width)
                        .padding(-outset)
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: isFocused) { _, focused in
                keyboardNavigation = OMFocusRing.keyboardNavigation(
                    afterFocusMovedTo: focused, byKeyPress: NSApp.currentEvent?.type == .keyDown
                )
            }
            // A click on the control that has the focus already moves nothing.
            .simultaneousGesture(TapGesture().onEnded { keyboardNavigation = false })
    }
}
