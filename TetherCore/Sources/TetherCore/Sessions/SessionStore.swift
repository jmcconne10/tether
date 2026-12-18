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
    /// Tools that may be waiting for approval: when the deadline passes with no other event in the session, the store
    /// infers an approval wait (ADR 0003). Set from `tool.inferApprovalAfterMs`; any later event clears it.
    /// The "guess when Antigravity is waiting for approval" setting (on by default, research §9 decision 3).
    public var inferApprovalWaits = true {
        didSet {
            guard !inferApprovalWaits else { return }
            pendingApprovals = [:]
            sessions = sessions.mapValues { $0.withdrawingGuess(at: now()) }
        }
    }

    private var pendingApprovals: [SessionKey: (deadline: Date, tool: TetherEvent.Tool)] = [:]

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
        pendingApprovals[key] = nil  // any event in the session means it isn't silently waiting
        if inferApprovalWaits, event.kind == .toolStarted, let ms = event.tool?.inferApprovalAfterMs, let tool = event.tool {
            pendingApprovals[key] = (now().addingTimeInterval(Double(ms) / 1000), tool)
        }
        if event.kind == .sessionEnded {
            sessions[key] = nil
            return
        }
        sessions[key] = sessions[key]?.applying(event) ?? Session(first: event)
    }

    /// When the app should next call `fireDueApprovalWaits()`. nil when nothing is pending.
    public var nextApprovalDeadline: Date? {
        pendingApprovals.values.map(\.deadline).min()
    }

    /// Turns every pending tool whose deadline has passed into an inferred approval wait. The app calls this from a
    /// task that sleeps until `nextApprovalDeadline`.
    public func fireDueApprovalWaits() {
        let date = now()
        for (key, pending) in pendingApprovals where pending.deadline <= date {
            pendingApprovals[key] = nil
            guard let session = sessions[key] else { continue }
            let guess = TetherEvent(id: UUID(), time: date, agent: key.agent, session: .init(id: key.id),
                                    kind: .attentionPermission, tool: pending.tool,
                                    attention: .init(reason: .permission, confidence: .inferred))
            sessions[key] = session.applying(guess)
        }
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
