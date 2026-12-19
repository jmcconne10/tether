import CoreGraphics
import Foundation

/// Where the overlay goes on one display (CLAUDE.md decision 7: public APIs only).
public struct NotchLayout: Sendable, Equatable {
    /// True on a screen with a camera notch; false means Tether draws a pill instead.
    public var hasNotch: Bool
    /// Size of the notch, or of the pill drawn in its place.
    public var notchSize: CGSize
    /// The fixed overlay window, anchored to the top center of the display, in global coordinates.
    public var windowFrame: CGRect

    /// Width of the pill drawn on screens without a notch: about a notch's width, so it reads as the same thing.
    public static let pillWidth: CGFloat = 200
    /// Used when the menu bar is auto-hidden, so its height can't be read from the visible frame.
    public static let fallbackMenuBarHeight: CGFloat = 24

    public static func compute(for display: DisplayInfo, windowSize: CGSize) -> NotchLayout {
        let frame = display.frame
        // AppKit's y axis points up, so the top edge is maxY.
        let window = CGRect(x: frame.midX - windowSize.width / 2, y: frame.maxY - windowSize.height,
                            width: windowSize.width, height: windowSize.height)
        if display.safeAreaTop > 0, let left = display.auxiliaryLeftWidth, let right = display.auxiliaryRightWidth {
            let size = CGSize(width: display.frame.width - left - right, height: display.safeAreaTop)
            return NotchLayout(hasNotch: true, notchSize: size, windowFrame: window)
        }
        let menuBar = frame.maxY - display.visibleFrame.maxY
        let pill = CGSize(width: pillWidth, height: menuBar > 0 ? menuBar : fallbackMenuBarHeight)
        return NotchLayout(hasNotch: false, notchSize: pill, windowFrame: window)
    }
}
