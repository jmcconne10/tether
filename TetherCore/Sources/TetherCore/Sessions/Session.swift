import Foundation

/// A session's derived state (CLAUDE.md decision 4). Removal (session.ended, dead process, idle timeout)
/// is handled by SessionStore, so there's no `ended` case.
public enum SessionState: Sendable, Equatable {
    case idle, working, needsPermission, needsInput
    /// Done but not yet seen. `error` is set when the turn failed.
    case finished(error: String?)

    /// Higher needs the user more. Orders the session list and picks the menu bar icon.
    public var urgency: Int {
        switch self {
        case .idle: 0
        case .working: 1
        case .finished: 2
        case .needsInput: 3
        case .needsPermission: 4
        }
    }

    /// Waiting for the user, or finished and not yet seen.
    public var needsUser: Bool {
        switch self {
        case .idle, .working: false
        case .needsPermission, .needsInput, .finished: true
        }
    }

    public var isFinished: Bool {
        if case .finished = self { true } else { false }
    }
}

/// Identifies a session across agents: "<agent>:<native session id>" (CLAUDE.md decision 3).
public struct SessionKey: Sendable, Hashable, CustomStringConvertible {
    public var agent: String
    public var id: String

    public init(agent: String, id: String) {
        self.agent = agent
        self.id = id
    }

    public var description: String { "\(agent):\(id)" }
}

/// One agent session, updated by applying events. Pure value logic, so the state table is unit-testable
/// without a clock or process lookup (those live in SessionStore).
public struct Session: Sendable, Equatable {
    public private(set) var key: SessionKey
    public var state: SessionState
    public private(set) var cwd: String?
    /// The root conversation for a subagent (Antigravity rootConversationId). Its row rolls up into the root's.
    public private(set) var parentID: String?
    /// Which product of the agent, e.g. "antigravity-ide" (docs/protocol.md §2). For the menu.
    public private(set) var product: String?
    /// The agent's PID, for the liveness check. nil when unknown (e.g. bare payloads).
    public private(set) var agentPID: Int32?
    /// The processes the agent runs under, nearest first, up to its terminal or editor app. For "is the user looking at
    /// it?" and for jumping to it. Empty when unknown.
    public private(set) var hostChain: [Int32] = []
    /// The terminal the agent runs in, e.g. "/dev/ttys004". nil when unknown or not in a terminal.
    public private(set) var tty: String?
    /// The project's root folders, when the agent reports them. Unlike `cwd`, they don't follow the agent around.
    public private(set) var workspacePaths: [String]?
    public private(set) var lastEventAt: Date
    /// When `state` last changed; the menu shows the session's age from this.
    public private(set) var stateChangedAt: Date
    /// True while `state` came from an inferred event (a guess, e.g. Antigravity's approval wait). The UI must say so.
    public private(set) var attentionIsInferred = false
    /// The last event was a Stop that left background work running (Antigravity fullyIdle false).
    public private(set) var waitingOnBackground = false
    /// The last event ended the turn (finished, failed or interrupted). Survives being marked as seen.
    public private(set) var turnEnded = false

    /// A permission request whose hook is still waiting for an answer.
    public struct OpenRequest: Sendable, Equatable, Identifiable {
        public var request: TetherEvent.Request
        public var toolName: String?
        public var toolInput: JSONValue?
        public var id: UUID { request.id }
    }

    /// Oldest first. The session needs permission for as long as any is open.
    public private(set) var openRequests: [OpenRequest] = []

    /// The user answered a request in Tether.
    func answering(_ id: UUID, at date: Date) -> Session {
        guard openRequests.contains(where: { $0.id == id }) else { return self }
        var next = self
        next.openRequests.removeAll { $0.id == id }
        // The next hook only comes when the tool ends, which can be minutes away.
        if next.openRequests.isEmpty, state == .needsPermission {
            next.state = .working
            next.stateChangedAt = date
        }
        return next
    }

    /// The request can't be answered in Tether any more (its hook ended, or Tether stopped waiting).
    /// The state stays: the agent's own prompt is most likely still waiting.
    func closingRequest(_ id: UUID) -> Session {
        var next = self
        next.openRequests.removeAll { $0.id == id }
        return next
    }

    /// The folder's last path component, e.g. "demo" for /Users/dev/projects/demo.
    public var projectName: String {
        guard let cwd else { return key.id }
        return URL(filePath: cwd).lastPathComponent
    }

    /// A session can be first seen at any event (e.g. Tether started mid-turn), so start idle and apply it.
    public init(first event: TetherEvent) {
        key = SessionKey(agent: event.agent, id: event.session.id)
        state = .idle
        lastEventAt = event.time
        stateChangedAt = event.time
        self = applying(event)
    }

    /// The state table in docs/protocol.md §3.
    public func applying(_ event: TetherEvent) -> Session {
        var next = self
        next.cwd = event.session.cwd ?? cwd
        next.parentID = event.session.parentID ?? parentID
        next.product = event.product ?? product
        next.agentPID = event.host?.agentPID ?? agentPID
        if let chain = event.host?.processChain {
            next.hostChain = chain.map(\.pid)
            next.tty = event.host?.tty  // with the chain: a resumed session can move out of a terminal
        }
        next.workspacePaths = event.session.workspacePaths ?? workspacePaths
        next.lastEventAt = event.time
        switch event.kind {
        case .sessionStarted, .turnInterrupted:
            next.state = .idle
        case .turnStarted, .toolStarted, .toolFinished:
            next.state = .working
        case .attentionPermission:
            // Claude's generic permission_prompt notification names no tool. While the session is already
            // waiting for an answer (AskUserQuestion), it's that same prompt, so keep needsInput.
            if state == .needsInput, event.tool == nil { break }
            next.state = .needsPermission
        case .attentionInput:
            // Claude's idle_prompt arrives ~60 s after a turn ends and means "waiting for your next prompt",
            // which finished/idle already say. Without this, a turn marked as seen would re-alert.
            if event.attention?.reason == .idle, state == .idle || state.isFinished { break }
            next.state = .needsInput
        case .turnFinished:
            // Background tasks still running: the agent will keep going, so don't alert yet.
            next.state = event.outcome?.backgroundWork == true ? .working : .finished(error: nil)
        case .turnFailed:
            next.state = .finished(error: event.outcome?.error ?? event.outcome?.reason ?? "Failed")
        case .sessionEnded:
            break  // SessionStore removes the session
        }
        switch event.kind {
        case .toolFinished:
            // Approved in the terminal. Claude leaves the hook running then, so the tool's end is the only sign of it
            // (measured 2026-12-20, docs/research.md §3.4). Its input identifies it, for lack of a tool id.
            if let input = event.toolInput, let index = next.openRequests.firstIndex(where: {
                $0.toolName == event.tool?.name && $0.toolInput == input
            }) { next.openRequests.remove(at: index) }
        case .turnFinished where event.outcome?.backgroundWork == true:
            break  // a subagent may still be asking
        case .sessionStarted, .turnStarted, .turnFinished, .turnFailed, .turnInterrupted:
            next.openRequests = []
        default:
            break
        }
        if let request = event.request {
            next.openRequests.append(OpenRequest(request: request, toolName: event.tool?.name, toolInput: event.toolInput))
        }
        // Other tools can run while one waits; their events don't answer it.
        if !next.openRequests.isEmpty { next.state = .needsPermission }
        // A permission request says whether it's a guess; anything that leaves needsPermission ends the guess.
        if next.state != .needsPermission {
            next.attentionIsInferred = false
        } else if event.kind == .attentionPermission {
            next.attentionIsInferred = event.attention?.confidence == .inferred
        }
        next.waitingOnBackground = event.kind == .turnFinished && event.outcome?.backgroundWork == true
        next.turnEnded = switch event.kind {
        case .turnFinished: !next.waitingOnBackground
        case .turnFailed, .turnInterrupted: true
        default: false
        }
        if next.state != state { next.stateChangedAt = event.time }
        return next
    }

    /// Takes back an inferred alert (the user turned guessing off): the tool was running when the guess was made, so
    /// the session goes back to working. A reported state is left alone.
    public func withdrawingGuess(at date: Date) -> Session {
        guard attentionIsInferred else { return self }
        var next = self
        next.state = .working
        next.attentionIsInferred = false
        next.stateChangedAt = date
        return next
    }

    /// A parent that stopped with background work, now that its subagents are done, has really finished (the
    /// Antigravity App's last parent Stop can stay fullyIdle false; plan decision 6).
    func finishingBackgroundWork(at date: Date) -> Session {
        guard state == .working, waitingOnBackground else { return self }
        var next = self
        next.state = .finished(error: nil)
        next.waitingOnBackground = false
        next.turnEnded = true
        next.stateChangedAt = date
        return next
    }

    /// A working session that has gone quiet too long (e.g. a cancelled Antigravity turn) goes back to idle.
    func goingIdle(at date: Date) -> Session {
        guard state == .working else { return self }
        var next = self
        next.state = .idle
        next.waitingOnBackground = false
        next.stateChangedAt = date
        return next
    }

    /// This session as its row shows it, with a subagent's alert taking over when it needs the user more
    /// (needsPermission or needsInput only: a subagent finishing or working never changes the row).
    func rolledUp(with children: [Session]) -> Session {
        let waiting = children.filter { $0.state == .needsPermission || $0.state == .needsInput }
        guard let child = waiting.max(by: { $0.state.urgency < $1.state.urgency }),
              child.state.urgency > state.urgency else { return self }
        var row = self
        row.state = child.state
        row.attentionIsInferred = child.attentionIsInferred
        row.stateChangedAt = child.stateChangedAt
        return row
    }

    /// The user has seen this session. Clears a finished alert; a session that's working or waiting on
    /// the user keeps its state, because it still needs them (CLAUDE.md decision 4).
    public func markedSeen(at date: Date) -> Session {
        guard state.isFinished else { return self }
        var next = self
        next.state = .idle
        next.stateChangedAt = date
        return next
    }
}
