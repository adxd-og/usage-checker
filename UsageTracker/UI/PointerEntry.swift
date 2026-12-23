import AppKit

/// Calls back each time the pointer enters a view, whichever app is in front (spec 2026-12-23 UX
/// pass § U2, S15): the menu bar item builds its tooltip there.
///
/// A responder because a tracking area sends its owner the entry and the exit. The area does not keep
/// its owner: whoever makes one holds it for as long as the view.
final class PointerEntry: NSResponder {
    private let onEnter: () -> Void

    init(view: NSView, onEnter: @escaping () -> Void) {
        self.onEnter = onEnter
        super.init()
        // `.inVisibleRect` follows the view as it grows and shrinks, and the rect is not read.
        view.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PointerEntry is made in code only")
    }

    override func mouseEntered(with event: NSEvent) {
        onEnter()
    }

    override func mouseExited(with event: NSEvent) {}
}
