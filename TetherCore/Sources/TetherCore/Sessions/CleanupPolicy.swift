import Foundation

/// How quiet sessions of one agent are cleaned up (docs/protocol.md §3, Cleanup).
public struct CleanupPolicy: Sendable {
    /// A session whose agent process is alive is kept however quiet it is.
    public var keepWhileProcessAlive = true
    /// A session still working after this long with no event goes back to idle.
    public var staleWorkingAfter: TimeInterval?

    public init(keepWhileProcessAlive: Bool = true, staleWorkingAfter: TimeInterval? = nil) {
        self.keepWhileProcessAlive = keepWhileProcessAlive
        self.staleWorkingAfter = staleWorkingAfter
    }

    public static let standard = CleanupPolicy()
    /// Antigravity has no session-end hook and the App's agent process (language_server) outlives every conversation,
    /// so a live process proves nothing; and a cancel sends no hook, so a quiet *working* session goes back to idle
    /// after 10 minutes (owner, 2026-12-18). docs/antigravity-decisions.md D1, D2.
    public static let antigravity = CleanupPolicy(keepWhileProcessAlive: false, staleWorkingAfter: 600)
}
