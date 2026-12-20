import Darwin
import Foundation

/// Sends envelope bytes over the app's Unix socket, then closes. Never blocks for long and never raises
/// SIGPIPE, because either would stall or kill the helper and, through it, the agent's hook (CLAUDE.md
/// decision 2). Failures are silent: the helper has nothing useful to do with them.
public struct UnixSocketSender: EnvelopeSender {
    public var timeoutSeconds: Int

    public init(timeoutSeconds: Int = 1) {
        self.timeoutSeconds = timeoutSeconds
    }

    /// Sends and closes.
    public func send(_ data: Data, toSocketAt path: String) {
        guard let fd = connected(to: path) else { return }
        defer { close(fd) }
        _ = writeAll(data, to: fd)
    }

    /// Sends, then waits up to `timeout` seconds for the app to answer. nil when there's no answer: the app closed the
    /// connection, quit, or didn't decide in time.
    public func request(_ data: Data, toSocketAt path: String, timeout: TimeInterval) -> Data? {
        guard let fd = connected(to: path) else { return nil }
        defer { close(fd) }
        // The NUL says "that's all, and I'm waiting". Closing our sending side would say the first half too, but then the
        // app couldn't tell when this hook is gone.
        guard writeAll(data + [0], to: fd) else { return nil }
        let deadline = ContinuousClock.now + .seconds(timeout)
        var reply = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let left = ContinuousClock.now.duration(to: deadline) / .milliseconds(1)
            guard left > 0 else { return nil }
            var poller = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, Int32(left.rounded(.up)))
            if ready < 0, errno == EINTR { continue }
            guard ready == 1 else { return nil }
            let count = read(fd, &buffer, buffer.count)
            if count == 0 { return reply.isEmpty ? nil : reply }
            guard count > 0 else { return nil }
            reply.append(contentsOf: buffer[0..<count])
            guard reply.count <= Self.maxReplyBytes else { return nil }
        }
    }

    static let maxReplyBytes = 1 << 20

    /// A connected socket with bounded writes, or nil.
    private func connected(to path: String) -> Int32? {
        guard let address = UnixSocketAddress.make(path: path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var succeeded = false
        defer { if !succeeded { close(fd) } }

        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        // Connect without blocking, then wait at most the timeout. SO_SNDTIMEO doesn't cover connect(), and a
        // hung app with a full backlog could otherwise stall the hook.
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        if UnixSocketAddress.withSockaddr(address, { connect(fd, $0, $1) }) != 0 {
            guard errno == EINPROGRESS || errno == EAGAIN else { return nil }
            var poller = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            guard poll(&poller, 1, Int32(timeoutSeconds * 1000)) == 1 else { return nil }
            var error: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0, error == 0 else { return nil }
        }
        _ = fcntl(fd, F_SETFL, flags)  // back to blocking writes, bounded by SO_SNDTIMEO
        succeeded = true
        return fd
    }
}
