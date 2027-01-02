import Foundation

// The messages in docs/protocol.md §5.

extension KeypadRow {
    /// `agent` is the name the notch shows, which the app decides.
    public init(session: Session, agent: String) {
        self.init(id: session.key.description, name: session.projectName, agent: agent, state: session.state,
                  isGuess: session.attentionIsInferred, since: session.stateChangedAt)
    }

    /// Long enough for any name the board can show, and short enough that nine rows fit in its 8,192-byte line.
    static let maxNameBytes = 64
}

extension KeypadList {
    private struct Message: Encodable {
        struct Entry: Encodable {
            var slot: Int
            var id, name, agent, state: String
            var guess: Bool
            var age: Int
        }
        var v = 1
        var type = "sessions"
        var more: Int
        var sessions: [Entry]
    }

    /// The `sessions` message, ending in a newline.
    public func line(at now: Date) -> Data {
        let entries = keys.enumerated().compactMap { slot, row in
            row.map {
                Message.Entry(slot: slot, id: $0.id, name: $0.name.cut(toBytes: KeypadRow.maxNameBytes), agent: $0.agent,
                              state: $0.state.keypadWord, guess: $0.isGuess,
                              age: max(0, Int(now.timeIntervalSince($0.since))))
            }
        }
        // Encoding plain strings and numbers can't fail.
        let data = try? JSONEncoder().encode(Message(more: more, sessions: entries))
        return (data ?? Data()) + Data("\n".utf8)
    }
}

extension SessionState {
    /// The error of a failed turn is left out on purpose: it can hold text from the agent.
    fileprivate var keypadWord: String {
        switch self {
        case .idle: "idle"
        case .working: "working"
        case .needsPermission: "permission"
        case .needsInput: "input"
        case .finished(error: nil): "finished"
        case .finished: "failed"
        }
    }
}

extension String {
    /// As many whole characters as fit.
    fileprivate func cut(toBytes limit: Int) -> String {
        var size = 0
        return String(prefix { character in
            size += character.utf8.count
            return size <= limit
        })
    }
}

/// A message from the board.
public enum KeypadMessage: Sendable, Equatable {
    case hello
    /// A key was tapped.
    case open(id: String)
    /// The answer to Wi-Fi details.
    case wifi(saved: Bool)

    /// nil for anything else: unknown types, and the chip's own startup text.
    public init?(line: Data) {
        struct Message: Decodable {
            var type: String
            var id: String?
            var ok: Bool?
        }
        guard let message = try? JSONDecoder().decode(Message.self, from: line) else { return nil }
        switch (message.type, message.id, message.ok) {
        case ("hello", _, _): self = .hello
        case ("open", let id?, _): self = .open(id: id)
        case ("wifi", _, let ok?): self = .wifi(saved: ok)
        default: return nil
        }
    }

    /// Asks the board to say hello. Without it, a Tether that restarts within 15 s would wait forever, because the board
    /// never noticed it was gone.
    static let askForHello = Data(#"{"v":1,"type":"hello"}"#.utf8) + Data("\n".utf8)
}
