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
    /// Set when the socket listener couldn't start, so the menu can say why nothing is updating.
    public private(set) var listenerProblem: String?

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

    public func reportListenerFailure(_ error: any Error) {
        listenerProblem = switch error as? SocketListener.StartError {
        case .alreadyRunning:
            "Another copy of Tether is already running."
        case .system(let call, let code):
            "Can't listen for hooks (\(call) failed: \(String(cString: strerror(code))))."
        case .pathTooLong:
            "Can't listen for hooks (the socket path is too long)."
        case .notASocket:
            "Can't listen for hooks (a file that isn't a socket is in the way)."
        case nil:
            "Can't listen for hooks (\(error.localizedDescription))."
        }
    }

    /// The user has seen the "done" state. Only clears `done`; a running turn stays `working`.
    public func markSeen() {
        guard status == .done else { return }
        status = .idle
    }
}
