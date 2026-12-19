import AppKit

/// What the user is doing right now, for "are they already looking at this session?" (M7 plan decisions 3 and 4).
/// Neither value needs a macOS permission.
@MainActor
enum UserPresence {
    static var frontmostPID: Int32? {
        NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    /// Seconds since the last keyboard, mouse or trackpad input anywhere.
    static var secondsSinceInput: TimeInterval {
        // kCGAnyInputEventType, which Swift doesn't import because it's a C macro.
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }
}
