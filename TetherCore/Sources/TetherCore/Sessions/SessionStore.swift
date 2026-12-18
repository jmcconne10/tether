import Foundation
import Observation

/// All live agent sessions, keyed by "<agent>:<session id>". The single source of truth for the UI.
///
/// The clock, process lookup and idle timeout are injected so the cleanup rules can be unit tested
/// (docs/protocol.md §3, "Cleanup").
@MainActor
@Observable
public final class SessionStore {
    public private(set) var sessions: [SessionKey: Session] = [:]
    /// Set when the socket listener couldn't start, so the menu can say why nothing is updating.
    public private(set) var listenerProblem: String?

    private let liveness: any ProcessLiveness
    private let idleTimeout: TimeInterval
    private let now: @Sendable () -> Date

    public init(liveness: any ProcessLiveness, idleTimeout: TimeInterval = 3600,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.liveness = liveness
        self.idleTimeout = idleTimeout
        self.now = now
    }

    public func apply(_ event: TetherEvent) {
        // Headless runs (`claude -p`) have no one to alert, so they never become sessions.
        guard event.session.interactive != false else { return }
        let key = SessionKey(agent: event.agent, id: event.session.id)
        if event.kind == .sessionEnded {
            sessions[key] = nil
            return
        }
        sessions[key] = sessions[key]?.applying(event) ?? Session(first: event)
    }

    public func markSeen(_ key: SessionKey) {
        sessions[key] = sessions[key]?.markedSeen(at: now())
    }

    public func markAllSeen() {
        let date = now()
        sessions = sessions.mapValues { $0.markedSeen(at: date) }
    }

    /// What the menu bar icon shows: the state of the session that most needs the user. nil with no sessions.
    public var mostUrgentState: SessionState? {
        sessions.values.max { $0.state.urgency < $1.state.urgency }?.state
    }

    /// Most urgent first, then most recently active first.
    public var sortedSessions: [Session] {
        sessions.values.sorted {
            ($0.state.urgency, $0.lastEventAt) > ($1.state.urgency, $1.lastEventAt)
        }
    }

    /// Removes sessions whose agent process has died, and sessions with no known PID that have been quiet
    /// longer than the idle timeout. A session whose process is alive is kept however quiet it is.
    /// The app calls this on a timer (docs/protocol.md §3, Cleanup).
    public func sweep() {
        let date = now()
        sessions = sessions.filter { _, session in
            if let pid = session.agentPID {
                return liveness.isAlive(pid: pid)
            }
            return date.timeIntervalSince(session.lastEventAt) <= idleTimeout
        }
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
}
