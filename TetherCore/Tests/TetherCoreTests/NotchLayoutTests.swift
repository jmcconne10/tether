import CoreGraphics
import Foundation
import Testing
@testable import TetherCore

/// Notch geometry from public NSScreen values (CLAUDE.md decision 7, docs/research.md §3.1). Expected values are
/// worked out by hand from the screen numbers.
@Suite struct NotchLayoutTests {
    let window = CGSize(width: 640, height: 300)

    /// A 14-inch MacBook Pro at its default scaling: 1512×982 points, 32 pt notch, 657 pt menu bar either side.
    let builtIn = DisplayInfo(id: 1, name: "Built-in Retina Display", isBuiltin: true, isPrimary: true,
                              frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                              visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
                              safeAreaTop: 32, auxiliaryLeftWidth: 657, auxiliaryRightWidth: 657)

    @Test("A notched screen: the notch is what the menu bar strips leave, as tall as the safe-area inset")
    func notchedScreen() {
        let layout = NotchLayout.compute(for: builtIn, windowSize: window)
        #expect(layout.hasNotch)
        #expect(layout.notchSize == CGSize(width: 198, height: 32))
    }

    /// A 27-inch external display to the right of the built-in one and lower: 2560×1440, no notch, 25 pt menu bar.
    let external = DisplayInfo(id: 2, name: "Studio Display", isBuiltin: false, isPrimary: false,
                               frame: CGRect(x: 1512, y: -200, width: 2560, height: 1440),
                               visibleFrame: CGRect(x: 1512, y: -200, width: 2560, height: 1415))

    @Test("The window hangs from the top center of its own display, also off the primary's origin")
    func windowFrameTopCenter() {
        #expect(NotchLayout.compute(for: builtIn, windowSize: window).windowFrame
                == CGRect(x: 436, y: 682, width: 640, height: 300))
        // midX = 1512 + 1280 = 2792 → x = 2472; maxY = -200 + 1440 = 1240 → y = 940.
        #expect(NotchLayout.compute(for: external, windowSize: window).windowFrame
                == CGRect(x: 2472, y: 940, width: 640, height: 300))
    }

    @Test("No notch: a pill as tall as the menu bar, at the pill width")
    func pillOnPlainScreen() {
        let layout = NotchLayout.compute(for: external, windowSize: window)
        #expect(!layout.hasNotch)
        #expect(layout.notchSize == CGSize(width: NotchLayout.pillWidth, height: 25))
    }

    @Test("No notch and an auto-hidden menu bar: the pill falls back to the standard menu bar height")
    func pillWithHiddenMenuBar() {
        var display = external
        display.visibleFrame = display.frame
        #expect(NotchLayout.compute(for: display, windowSize: window).notchSize.height == NotchLayout.fallbackMenuBarHeight)
    }

    @Test("A safe-area inset without both menu bar strips isn't trusted as a notch")
    func halfNotchDataMeansPill() {
        var display = builtIn
        display.auxiliaryRightWidth = nil
        #expect(!NotchLayout.compute(for: display, windowSize: window).hasNotch)
    }
}
