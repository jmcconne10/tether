import Foundation

/// Which display the user wants the overlay on, saved in UserDefaults.
public enum DisplayPreference: Sendable, Hashable, Codable {
    /// The built-in display while it's on (lid open), otherwise the display with the menu bar.
    case automatic
    /// A display the user picked. Display IDs can change when a display reconnects, so the name is kept too.
    case display(id: UInt32, name: String)
}

/// Picks the display for the overlay (CLAUDE.md decision 7: let the user choose; always have a fallback).
public enum DisplayChooser {
    public static func choose(from displays: [DisplayInfo], preference: DisplayPreference) -> DisplayInfo? {
        if case .display(let id, let name) = preference {
            // Same ID and name first. Then the name alone: IDs can change on reconnect, and an old ID can come back on
            // a different display, so an ID match alone isn't trusted. Gone → Automatic, but the preference is kept,
            // so the overlay returns when that display does.
            if let match = displays.first(where: { $0.id == id && $0.name == name })
                ?? displays.first(where: { $0.name == name }) {
                return match
            }
        }
        return displays.first(where: \.isBuiltin) ?? displays.first(where: \.isPrimary) ?? displays.first
    }
}
