import Foundation

/// A row that has just started needing the user (docs/protocol.md §3). Returned by SessionStore when a change causes
/// it, so each wait alerts once however many hooks report it.
public struct AttentionAlert: Sendable, Equatable {
    /// The row as the UI shows it, with any subagent's alert rolled up into it.
    public var session: Session
}
