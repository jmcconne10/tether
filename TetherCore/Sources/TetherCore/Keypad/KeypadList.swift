import Foundation

/// One session as the desk keypad shows it (docs/protocol.md §5). These are the only things about a session that may
/// leave the Mac over USB: never prompts, commands, or the error text of a failed turn.
public struct KeypadRow: Sendable, Equatable {
    public var id: String
    public var name: String
    public var agent: String
    public var state: SessionState
    public var isGuess: Bool
    /// When it entered this state.
    public var since: Date

    public init(id: String, name: String, agent: String, state: SessionState, isGuess: Bool, since: Date) {
        self.id = id
        self.name = name
        self.agent = agent
        self.state = state
        self.isGuess = isGuess
        self.since = since
    }
}

/// What's on the nine keys, and how many rows didn't fit.
public struct KeypadList: Sendable, Equatable {
    /// One entry per key, nil when it's empty.
    public var keys: [KeypadRow?]
    public var more: Int
}
