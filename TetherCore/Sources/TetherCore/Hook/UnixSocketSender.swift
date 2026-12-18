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

    public func send(_ data: Data, toSocketAt path: String) {
        guard let address = UnixSocketAddress.make(path: path) else { return }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }

        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        // Connect without blocking, then wait at most the timeout. SO_SNDTIMEO doesn't cover connect(), and a
        // hung app with a full backlog could otherwise stall the hook.
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        if UnixSocketAddress.withSockaddr(address, { connect(fd, $0, $1) }) != 0 {
            guard errno == EINPROGRESS || errno == EAGAIN else { return }
            var poller = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            guard poll(&poller, 1, Int32(timeoutSeconds * 1000)) == 1 else { return }
            var error: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0, error == 0 else { return }
        }
        _ = fcntl(fd, F_SETFL, flags)  // back to blocking writes, bounded by SO_SNDTIMEO

        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                guard written > 0 else { return }
                offset += written
            }
        }
    }
}
