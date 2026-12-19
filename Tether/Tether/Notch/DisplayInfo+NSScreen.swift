import AppKit
import TetherCore

extension DisplayInfo {
    /// Copies the values the notch logic needs out of an `NSScreen`, so that logic can live in TetherCore and be tested.
    @MainActor
    init?(screen: NSScreen) {
        guard let id = screen.displayID else { return nil }
        self.init(id: id, name: screen.localizedName, isBuiltin: CGDisplayIsBuiltin(id) != 0,
                  isPrimary: screen == NSScreen.screens.first,
                  frame: screen.frame, visibleFrame: screen.visibleFrame,
                  safeAreaTop: screen.safeAreaInsets.top,
                  auxiliaryLeftWidth: screen.auxiliaryTopLeftArea?.width,
                  auxiliaryRightWidth: screen.auxiliaryTopRightArea?.width)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
