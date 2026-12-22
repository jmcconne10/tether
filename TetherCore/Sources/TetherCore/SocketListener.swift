import Darwin
import Foundation
import os

/// Listens on a Unix domain socket and delivers each connection's bytes. A message ends at EOF, or at a NUL byte when the
/// client wants to keep the connection open for an answer (JSON never contains a raw NUL). Decoding is HookPipeline's job.
///
/// Thread safety: all mutable state is touched only on `queue` (a private serial queue), which is why the
/// class can promise `Sendable` by hand (`@unchecked`). The compiler can't verify that confinement itself.
public final class SocketListener: @unchecked Sendable {
    public enum StartError: Error, Equatable {
        case pathTooLong
        /// Another process (most likely another copy of Tether) is already listening on this path.
        case alreadyRunning
        /// Something other than a socket is at the path. We never delete it.
        case notASocket
        case system(call: String, errno: Int32)
    }

    public let path: String
    /// The connection is nil when the client already finished sending by closing, so it can't be answered.
    private let onMessage: @Sendable (Data, HookConnection?) -> Void
    private let queue = DispatchQueue(label: "io.github.jmcconne10.tether.socket")
    private static let log = Logger(subsystem: "io.github.jmcconne10.tether", category: "socket")

    // Only touched on `queue`.
    private var listenFD: Int32 = -1
    private var acceptSource: (any DispatchSourceRead)?

    /// A cap stops a misbehaving client from filling memory. It's the helper's own payload cap plus room for the envelope,
    /// so nothing the helper sends is dropped here.
    static let maxMessageBytes = HookHelper.maxPayloadBytes + (256 << 10)
    /// How long a client may go silent before we give up on it, so one stuck client can't block the queue.
    static let readTimeoutSeconds = 2
    /// How long the app has to pick up a request before its hook is let go (a hung main thread must not hold an agent).
    static let claimTimeoutSeconds: TimeInterval = 2

    public init(path: String, onMessage: @escaping @Sendable (Data, HookConnection?) -> Void) {
        self.path = path
        self.onMessage = onMessage
    }

    public convenience init(path: String, onData: @escaping @Sendable (Data) -> Void) {
        self.init(path: path, onMessage: { data, _ in onData(data) })
    }

    /// Creates the folder and socket and starts listening. Quick and non-blocking, so it's fine to call from
    /// the main thread.
    public func start() throws {
        try queue.sync { try startOnQueue() }
    }

    /// Stops listening and removes the socket file, so hooks fail fast instead of connecting to nothing.
    public func stop() {
        queue.sync { stopOnQueue() }
    }

    private func startOnQueue() throws {
        // Already listening: do nothing, rather than mistake our own socket for another Tether's.
        guard listenFD < 0 else { return }
        guard let address = UnixSocketAddress.make(path: path) else { throw StartError.pathTooLong }

        // Folder: owner-only (0700). If it already existed with looser permissions, tighten it.
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try check(chmod(folder, 0o700), "chmod folder")

        try removeStaleSocket()

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        try check(fd, "socket")
        do {
            try check(UnixSocketAddress.withSockaddr(address) { bind(fd, $0, $1) }, "bind")
            // bind() creates the socket file using the process umask. Tighten it to owner-only right away.
            // The brief gap doesn't matter: nobody else can enter the 0700 folder.
            try check(chmod(path, 0o600), "chmod socket")
            try check(listen(fd, 16), "listen")
            // Non-blocking, so acceptPending() can drain every waiting connection and stop when none are left.
            try check(fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK), "fcntl")
        } catch {
            close(fd)
            throw error
        }
        listenFD = fd

        // A dispatch source runs a handler on `queue` whenever the socket has connections waiting, so no
        // thread sits blocked in accept().
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptPending() }
        source.setCancelHandler { close(fd) }
        source.resume()
        acceptSource = source
    }

    /// A socket file can outlive its process (a crash skips cleanup). Remove it only when it's really stale:
    /// if a connect succeeds, another Tether is running there and we must not take its socket.
    private func removeStaleSocket() throws {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno == ENOENT { return }  // nothing there: the normal case
            throw StartError.system(call: "lstat", errno: errno)
        }
        guard info.st_mode & S_IFMT == S_IFSOCK else { throw StartError.notASocket }
        if let probe = connectToUnixSocket(path: path) {
            close(probe)
            throw StartError.alreadyRunning
        }
        try check(unlink(path), "unlink stale socket")
    }

    private func stopOnQueue() {
        guard listenFD >= 0 else { return }
        acceptSource?.cancel()  // its cancel handler closes the socket
        acceptSource = nil
        listenFD = -1
        unlink(path)
    }

    private func acceptPending() {
        while true {
            let client = accept(listenFD, nil, nil)
            guard client >= 0 else { return }  // EAGAIN: no more waiting connections
            handle(client)
        }
    }

    /// Reads one connection to EOF, decodes it, and delivers it. Runs on `queue`, one client at a time.
    private func handle(_ client: Int32) {
        var connection: HookConnection?
        defer { if connection == nil { close(client) } }
        // Ask the kernel which user is on the other end (CLAUDE.md: check the peer UID on accept).
        var peerUID = uid_t()
        var peerGID = gid_t()
        guard getpeereid(client, &peerUID, &peerGID) == 0, isAllowedPeer(peerUID: peerUID, ownUID: getuid()) else {
            Self.log.notice("Rejected a connection from uid \(peerUID, privacy: .public)")
            return
        }
        // On macOS an accepted socket inherits O_NONBLOCK from the listener; we want blocking reads with a timeout.
        _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
        var timeout = timeval(tv_sec: Self.readTimeoutSeconds, tv_usec: 0)
        _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        guard let (data, wantsReply) = readMessage(client) else {
            Self.log.debug("Dropped a connection: timed out, failed, or too large")
            return
        }
        // A connection that sends nothing is a liveness probe (another Tether checking whether this socket is
        // in use, see removeStaleSocket), not a message.
        guard !data.isEmpty else { return }
        // Log only the size, never the bytes: payloads can contain prompts (CLAUDE.md privacy rule).
        Self.log.debug("Received \(data.count, privacy: .public) bytes")
        if wantsReply {
            connection = HookConnection(fd: client)  // owns the socket from here
            connection?.releaseUnlessClaimed(within: Self.claimTimeoutSeconds)
        }
        onMessage(data, connection)
    }

    /// nil on timeout, error, or a payload over the cap.
    private func readMessage(_ fd: Int32) -> (data: Data, wantsReply: Bool)? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count == 0 { return (data, false) }  // EOF: the client closed its end
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if let end = buffer[0..<count].firstIndex(of: 0) {
                data.append(contentsOf: buffer[0..<end])
                return data.count > Self.maxMessageBytes ? nil : (data, true)
            }
            data.append(contentsOf: buffer[0..<count])
            if data.count > Self.maxMessageBytes { return nil }
        }
    }

    /// C calls report failure as -1 and set `errno`; turn that into a Swift error.
    private func check(_ result: Int32, _ call: String) throws {
        if result < 0 { throw StartError.system(call: call, errno: errno) }
    }
}

/// Only processes running as the same user as Tether may talk to it.
func isAllowedPeer(peerUID: uid_t, ownUID: uid_t) -> Bool {
    peerUID == ownUID
}
