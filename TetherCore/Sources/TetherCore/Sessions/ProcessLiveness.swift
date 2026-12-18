import Foundation

/// Answers "is this process still running?". A protocol so SessionStore tests can use a fake.
public protocol ProcessLiveness: Sendable {
    func isAlive(pid: Int32) -> Bool
}

/// The real check: `kill(pid, 0)` sends no signal, it only asks whether the process exists.
/// EPERM means it exists but belongs to another user, so it still counts as alive (CLAUDE.md decision 4).
/// PIDs can be reused after a process dies; the window is small and the cost (a stale row lingers) is low.
public struct KillProcessLiveness: ProcessLiveness {
    public init() {}

    public func isAlive(pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
