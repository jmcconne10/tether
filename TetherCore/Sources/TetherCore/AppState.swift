import Foundation
import Observation

/// What the menu bar icon shows in M1.
public enum Status: Sendable, Equatable {
    case idle, working, done
}

/// The app's single piece of UI state in M1. M2 replaces it with a per-session `SessionStore`.
///
/// `@MainActor`: all reads and writes happen on the main thread, where SwiftUI reads it too, so there are no
/// data races. Callers on other threads (the socket listener) must hop to the main actor first.
/// `@Observable`: SwiftUI views that read `status` or `lastEventAt` redraw automatically when they change.
@MainActor
@Observable
public final class AppState {
    public private(set) var status: Status = .idle
    /// When the last recognized hook event arrived. Unknown events don't count.
    public private(set) var lastEventAt: Date?

    public init() {}

    /// Applies one hook event. `date` is injectable so tests don't depend on the real clock.
    public func apply(_ message: HookMessage, at date: Date = .now) {
        switch message.hookEventName {
        case "UserPromptSubmit":
            status = .working
        case "Stop":
            status = .done
        default:
            // Other hook events (or ones Claude Code adds later) aren't wired up in M1. Ignore them
            // rather than guess.
            return
        }
        lastEventAt = date
    }

    /// The user has seen the "done" state. Only clears `done`; a running turn stays `working`.
    public func markSeen() {
        guard status == .done else { return }
        status = .idle
    }
}
