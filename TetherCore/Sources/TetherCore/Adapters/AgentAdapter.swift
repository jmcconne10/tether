import Foundation

/// Turns one agent's raw hook payloads into TetherEvents (CLAUDE.md decision 3). Adding an agent means
/// adding one of these, with no changes to core code.
public protocol AgentAdapter: Sendable {
    /// The envelope `agent` value this adapter handles, e.g. "claude-code".
    var agent: String { get }

    /// The normalized event, or nil for a hook Tether ignores or a payload it can't use.
    /// `id` and `now` are passed in so tests control them; `now` is used when the envelope has no time.
    func normalize(_ envelope: Envelope, id: UUID, now: Date) -> TetherEvent?
}
