import CoreGraphics
import Foundation

/// What Tether needs to know about one screen, copied out of `NSScreen` by the app so the notch logic can be tested
/// without AppKit. Rects are in AppKit's global coordinates: origin at the bottom left of the primary display, y up.
public struct DisplayInfo: Sendable, Equatable {
    /// `CGDirectDisplayID`. Can change when a display reconnects, so a saved choice also keeps the name.
    public var id: UInt32
    public var name: String
    public var isBuiltin: Bool
    /// The display that holds the menu bar (`NSScreen.screens.first`).
    public var isPrimary: Bool
    public var frame: CGRect
    /// The frame minus the menu bar and Dock; the gap at the top is the menu bar's height.
    public var visibleFrame: CGRect
    /// `safeAreaInsets.top`: the notch height, or 0 when there's no notch.
    public var safeAreaTop: CGFloat
    /// Widths of `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`, the menu bar strips either side of the notch.
    public var auxiliaryLeftWidth: CGFloat?
    public var auxiliaryRightWidth: CGFloat?

    public init(id: UInt32, name: String, isBuiltin: Bool, isPrimary: Bool, frame: CGRect, visibleFrame: CGRect,
                safeAreaTop: CGFloat = 0, auxiliaryLeftWidth: CGFloat? = nil, auxiliaryRightWidth: CGFloat? = nil) {
        self.id = id
        self.name = name
        self.isBuiltin = isBuiltin
        self.isPrimary = isPrimary
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeAreaTop = safeAreaTop
        self.auxiliaryLeftWidth = auxiliaryLeftWidth
        self.auxiliaryRightWidth = auxiliaryRightWidth
    }
}
