import CoreGraphics
import Foundation
import Testing
@testable import TetherCore

/// Display choice (CLAUDE.md decision 7). The built-in display vanishes from the list when the lid is closed.
@Suite struct DisplayChooserTests {
    static func display(_ id: UInt32, _ name: String, builtIn: Bool = false, primary: Bool = false) -> DisplayInfo {
        DisplayInfo(id: id, name: name, isBuiltin: builtIn, isPrimary: primary,
                    frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                    visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 775))
    }

    let builtIn = display(1, "Built-in Retina Display", builtIn: true)
    let studio = display(2, "Studio Display", primary: true)
    let dell = display(3, "DELL U2720Q")

    @Test("Automatic prefers the built-in display even when another one holds the menu bar")
    func automaticPrefersBuiltIn() {
        #expect(DisplayChooser.choose(from: [studio, builtIn, dell], preference: .automatic)?.id == 1)
    }

    @Test("Lid closed: Automatic falls back to the display with the menu bar; no displays gives nothing")
    func automaticWithLidClosed() {
        #expect(DisplayChooser.choose(from: [dell, studio], preference: .automatic)?.id == 2)
        #expect(DisplayChooser.choose(from: [], preference: .automatic) == nil)
    }

    @Test("A picked display is used while it's connected")
    func pickedDisplay() {
        #expect(DisplayChooser.choose(from: [builtIn, studio, dell], preference: .display(id: 3, name: "DELL U2720Q"))?.id == 3)
    }

    @Test("A picked display that came back with a new ID is found by its name")
    func pickedDisplayRenumbered() {
        let renumbered = Self.display(7, "DELL U2720Q")
        #expect(DisplayChooser.choose(from: [builtIn, renumbered], preference: .display(id: 3, name: "DELL U2720Q"))?.id == 7)
    }

    @Test("A picked display's old ID now on a different display isn't mistaken for it")
    func reusedIDIgnored() {
        let impostor = Self.display(3, "LG UltraFine")
        #expect(DisplayChooser.choose(from: [builtIn, impostor], preference: .display(id: 3, name: "DELL U2720Q"))?.id == 1)
    }

    @Test("A picked display that's unplugged falls back to Automatic")
    func pickedDisplayMissing() {
        #expect(DisplayChooser.choose(from: [builtIn, studio], preference: .display(id: 3, name: "DELL U2720Q"))?.id == 1)
    }
}
