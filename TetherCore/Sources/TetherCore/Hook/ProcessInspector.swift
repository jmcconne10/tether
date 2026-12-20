import Foundation

/// What the helper needs to know about one process.
public struct ProcessSnapshot: Sendable, Equatable {
    public var pid: Int32
    public var parentPID: Int32
    /// The executable's file name, e.g. "claude" or "zsh".
    public var name: String
    /// The controlling terminal, e.g. "/dev/ttys004", or nil.
    public var tty: String?
    /// The full argv, or nil if it couldn't be read. Only option names ever leave the helper.
    public var arguments: [String]?

    public init(pid: Int32, parentPID: Int32, name: String, tty: String? = nil, arguments: [String]? = nil) {
        self.pid = pid
        self.parentPID = parentPID
        self.name = name
        self.tty = tty
        self.arguments = arguments
    }
}

/// Reads the process table. Injected so the helper can be tested without real processes.
public protocol ProcessInspector: Sendable {
    func snapshot(pid: Int32) -> ProcessSnapshot?
}

/// Delivers envelope bytes to the app's socket. Injected so the helper can be tested without a socket.
public protocol EnvelopeSender: Sendable {
    func send(_ data: Data, toSocketAt path: String)
    /// Sends, then waits for the app's answer. nil when there's none.
    func request(_ data: Data, toSocketAt path: String, timeout: TimeInterval) -> Data?
}
