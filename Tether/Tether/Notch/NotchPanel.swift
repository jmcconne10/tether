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
        // Above the menu bar, so it can cover the notch area.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        // Every Space, next to full-screen apps, still during Space switches, skipped by Cmd-`.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isFloatingPanel = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
    }

    // Nothing in the overlay takes typing until M9, so it never takes focus from the user's editor.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The panel's root view. Clicks outside `activeRect` must reach the menu bar or the window behind (decision 7),
/// so `hitTest` returns nil there.
@MainActor
final class NotchContainerView: NSView {
    /// The part of the view that's currently drawn, in this view's coordinates (origin bottom left).
    var activeRect: NSRect = .zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        // `point` is in the superview's coordinates.
        let local = convert(point, from: superview)
        guard activeRect.contains(local) else { return nil }
        return super.hitTest(point)
    }
}
