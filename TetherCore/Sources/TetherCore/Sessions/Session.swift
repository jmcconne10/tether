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
    /// The agent's PID, for the liveness check. nil when unknown (e.g. bare payloads).
    public private(set) var agentPID: Int32?
    public private(set) var lastEventAt: Date
    /// When `state` last changed; the menu shows the session's age from this.
    public private(set) var stateChangedAt: Date
    /// True while `state` came from an inferred event (a guess, e.g. Antigravity's approval wait). The UI must say so.
    public private(set) var attentionIsInferred = false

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
        next.agentPID = event.host?.agentPID ?? agentPID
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
        // A permission request says whether it's a guess; anything that leaves needsPermission ends the guess.
        if next.state != .needsPermission {
            next.attentionIsInferred = false
        } else if event.kind == .attentionPermission {
            next.attentionIsInferred = event.attention?.confidence == .inferred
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
