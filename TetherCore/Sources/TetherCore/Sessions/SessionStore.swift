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

    private let cleanupPolicies: [String: CleanupPolicy]

    public init(liveness: any ProcessLiveness, idleTimeout: TimeInterval = 3600,
                now: @escaping @Sendable () -> Date = { Date() }, cleanupPolicies: [String: CleanupPolicy] = [:]) {
        self.cleanupPolicies = cleanupPolicies
        self.liveness = liveness
        self.idleTimeout = idleTimeout
        self.now = now
    }

    /// Returns the rows this event made need the user.
    @discardableResult
    public func apply(_ event: TetherEvent) -> [AttentionAlert] {
        alerts { update(event) }
    }

    /// Runs a change and returns the rows whose state it turned into one that needs the user. Comparing rows, not
    /// sessions, means a subagent's question alerts once, as its root; comparing states means the follow-up hooks for
    /// one wait (Claude's permission_prompt ~6 s after PermissionRequest) don't alert again.
    private func alerts(from change: () -> Void) -> [AttentionAlert] {
        let before = Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0.state) })
        change()
        return rows.filter { $0.state.needsUser && before[$0.key] != $0.state }.map(AttentionAlert.init)
    }

    private func update(_ event: TetherEvent) {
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
        if let session = sessions[key] { finishRootIfSubagentsDone(rootKey(of: session), at: event.time) }
    }

    /// When the app should next call `fireDueApprovalWaits()`. nil when nothing is pending.
    public var nextApprovalDeadline: Date? {
        pendingApprovals.values.map(\.deadline).min()
    }

    /// Turns every pending tool whose deadline has passed into an inferred approval wait. The app calls this from a
    /// task that sleeps until `nextApprovalDeadline`.
    /// Returns the rows it made need the user.
    @discardableResult
    public func fireDueApprovalWaits() -> [AttentionAlert] {
        alerts { inferDueApprovalWaits() }
    }

    private func inferDueApprovalWaits() {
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

    // MARK: Permission requests (PermissionReplies owns the connections)

    var openRequestIDs: Set<UUID> {
        Set(sessions.values.flatMap { $0.openRequests.map(\.id) })
    }

    func answerRequest(_ id: UUID) {
        let date = now()
        updateRequest(id) { $0.answering(id, at: date) }
    }

    func closeRequest(_ id: UUID) {
        updateRequest(id) { $0.closingRequest(id) }
    }

    private func updateRequest(_ id: UUID, _ change: (Session) -> Session) {
        guard let (key, session) = sessions.first(where: { $0.value.openRequests.contains { $0.id == id } }) else { return }
        sessions[key] = change(session)
    }

    /// The live session whose key is written this way, as notifications and the keypad send it back. nil once it has ended.
    public func key(forID id: String) -> SessionKey? {
        sessions.keys.first { $0.description == id }
    }

    /// Marks a row as seen: the session and, for a root, its subagents (their rows are folded into it).
    public func markSeen(_ key: SessionKey) {
        let date = now()
        for (other, session) in sessions where other == key || rootKey(of: session) == key {
            sessions[other] = session.markedSeen(at: date)
        }
    }

    public func markAllSeen() {
        let date = now()
        sessions = sessions.mapValues { $0.markedSeen(at: date) }
    }

    /// What the menu bar icon shows: the state of the row that most needs the user. nil with no sessions.
    public var mostUrgentState: SessionState? {
        rows.max { $0.state.urgency < $1.state.urgency }?.state
    }

    /// The menu's rows, most urgent first, then most recently active first.
    public var sortedSessions: [Session] {
        rows.sorted {
            ($0.state.urgency, $0.lastEventAt) > ($1.state.urgency, $1.lastEventAt)
        }
    }

    /// Removes sessions whose agent process has died, and sessions quiet longer than the idle timeout unless their
    /// agent's policy keeps them while the process is alive (the default). Then a policy's stale timeout sends quiet
    /// *working* sessions back to idle.
    /// The app calls this on a timer (docs/protocol.md §3, Cleanup).
    public func sweep() {
        let date = now()
        sessions = sessions.filter { key, session in
            let policy = cleanupPolicies[key.agent] ?? .standard
            if let pid = session.agentPID {
                guard liveness.isAlive(pid: pid) else { return false }
                if policy.keepWhileProcessAlive { return true }
            }
            return date.timeIntervalSince(session.lastEventAt) <= idleTimeout
        }.mapValues { session in
            guard let stale = cleanupPolicies[session.key.agent]?.staleWorkingAfter, session.state == .working,
                  date.timeIntervalSince(session.lastEventAt) > stale else { return session }
            return session.goingIdle(at: date)
        }
        pendingApprovals = pendingApprovals.filter { sessions[$0.key] != nil }
    }

    /// One row per session, except that a subagent whose root is known is folded into the root's row (plan
    /// decision 6): the user started one thing, so they see one row.
    var rows: [Session] {
        let children = Dictionary(grouping: sessions.values.filter { isListedUnderRoot($0) }) { rootKey(of: $0) }
        return sessions.values.filter { !isListedUnderRoot($0) }.map { $0.rolledUp(with: children[$0.key] ?? []) }
    }

    /// A root waiting only on background work whose subagents have all ended their turns is finished.
    private func finishRootIfSubagentsDone(_ rootKey: SessionKey, at date: Date) {
        guard let root = sessions[rootKey], root.waitingOnBackground else { return }
        let children = sessions.values.filter { $0.key != rootKey && self.rootKey(of: $0) == rootKey }
        guard !children.isEmpty, children.allSatisfy(\.turnEnded) else { return }
        sessions[rootKey] = root.finishingBackgroundWork(at: date)
    }

    private func rootKey(of session: Session) -> SessionKey {
        session.parentID.map { SessionKey(agent: session.key.agent, id: $0) } ?? session.key
    }

    private func isListedUnderRoot(_ session: Session) -> Bool {
        let root = rootKey(of: session)
        return root != session.key && sessions[root] != nil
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
