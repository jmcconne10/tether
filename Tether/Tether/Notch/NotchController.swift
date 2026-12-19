import AppKit
import SwiftUI

/// Builds the notch overlay and keeps it on the right screen.
///
/// M6 step 1 (window spike): a colored shape at the notch position from public APIs only, to prove the window level,
/// Spaces/full-screen behavior and click-through before building on them. Geometry and display choice move into
/// tested TetherCore code in steps 2 and 3.
@MainActor
final class NotchController {
    private var panel: NotchPanel?

    /// The window is fixed and large enough for the expanded list later; only the shape inside it changes.
    private static let windowSize = NSSize(width: 640, height: 300)
    /// Extra width either side of the physical notch, so the spike shape is visible past it.
    private static let spikeWingWidth: CGFloat = 30

    func show() {
        guard let screen = Self.preferredScreen() else { return }
        let size = Self.windowSize
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                           width: size.width, height: size.height)
        let shape = Self.notchSize(on: screen)
        let shapeSize = NSSize(width: shape.width + 2 * Self.spikeWingWidth, height: shape.height)

        let container = NotchContainerView(frame: NSRect(origin: .zero, size: size))
        // AppKit's y axis points up: the shape hugs the top edge of the window.
        container.activeRect = NSRect(x: (size.width - shapeSize.width) / 2, y: size.height - shapeSize.height,
                                      width: shapeSize.width, height: shapeSize.height)
        let hosting = NSHostingView(rootView: SpikeNotchView(shapeSize: shapeSize))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        let panel = self.panel ?? NotchPanel(contentRect: frame)
        panel.contentView = container
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
    }

    /// The built-in display if there is one (it disappears when the lid is closed), else the main display.
    private static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            else { return false }
            return CGDisplayIsBuiltin(id) != 0
        } ?? NSScreen.main
    }

    /// The notch's size from public APIs (decision 7): its height is the top safe-area inset, and its width is what
    /// the menu bar areas either side of it leave. No notch → a menu-bar-height pill.
    private static func notchSize(on screen: NSScreen) -> NSSize {
        let height = screen.safeAreaInsets.top
        if height > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return NSSize(width: screen.frame.width - left.width - right.width, height: height)
        }
        return NSSize(width: 224, height: screen.frame.maxY - screen.visibleFrame.maxY)
    }
}

/// Spike only: a shape at the notch that changes color on click, to show which clicks land on it.
private struct SpikeNotchView: View {
    let shapeSize: NSSize
    @State private var clicked = false

    var body: some View {
        UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
            .fill(clicked ? Color.green : Color.orange)
            .frame(width: shapeSize.width, height: shapeSize.height)
            .onTapGesture { clicked.toggle() }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
