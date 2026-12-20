import AppKit
import SwiftUI

/// The overlay window that sits over the notch (CLAUDE.md decision 7).
///
/// The window itself is a fixed, transparent rectangle at the top center of a screen. What the user sees is a SwiftUI
/// shape inside it; animating that is smooth, while resizing a window every frame is not (docs/research.md §3.1).
@MainActor
final class NotchPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        // Before `level`: setting this resets the level to .floating, which is below the menu bar, and macOS then pushes
        // the window down under the menu bar (seen 2026-12-19).
        isFloatingPanel = true
        // Above the menu bar, so it can cover the notch area.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        // Every Space, next to full-screen apps, still during Space switches, skipped by Cmd-`.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
    }

    // Nothing in the overlay takes typing (its buttons work without it), so it never takes focus from the user's editor.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The panel's root view. Clicks outside `activeRect` must reach the menu bar or the window behind (decision 7),
/// so `hitTest` returns nil there. A tracking area on the same rect reports hover.
@MainActor
final class NotchContainerView: NSView {
    /// The part of the view that's currently drawn, in this view's coordinates (origin bottom left).
    var activeRect: NSRect = .zero {
        didSet { if activeRect != oldValue { updateTrackingAreas() } }
    }
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? {
        // `point` is in the superview's coordinates.
        let local = convert(point, from: superview)
        guard activeRect.contains(local) else { return nil }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        // .activeAlways: the panel never becomes key, and hover must still work.
        let area = NSTrackingArea(rect: activeRect, options: [.mouseEnteredAndExited, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
        // The rect can move under a still pointer (the shape grew or shrank), which sends no enter or exit.
        if let window {
            let pointer = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            activeRect.contains(pointer) ? onMouseEntered?() : onMouseExited?()
        }
    }

    override func mouseEntered(with event: NSEvent) { onMouseEntered?() }
    override func mouseExited(with event: NSEvent) { onMouseExited?() }
}
