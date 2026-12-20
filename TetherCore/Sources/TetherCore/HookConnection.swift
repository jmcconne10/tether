import Darwin
import Dispatch
import Foundation

/// The app's end of a hook that is waiting for an answer. The open connection is the request's identity (docs/protocol.md
/// §3): whatever is written here reaches exactly the hook that asked.
///
/// Letting go of it closes the connection, and the hook then exits with no output, so a request nobody keeps can't hold up
/// an agent (CLAUDE.md decision 2).
///
/// Thread safety: the socket is touched only on `queue`, which is why `Sendable` is promised by hand.
public final class HookConnection: @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.jmcconne10.tether.reply")
    private var fd: Int32
    private var closeWatch: (any DispatchSourceRead)?
    private var claimed = false

    init(fd: Int32) {
        self.fd = fd
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit {
        // With a watch, its cancel handler closes the socket: a descriptor must outlive the source that reads it.
        if let closeWatch { closeWatch.cancel() } else if fd >= 0 { Darwin.close(fd) }
    }

    /// Sends the answer and closes. Does nothing if the connection is already closed.
    public func reply(_ data: Data) {
        queue.async { [self] in
            if fd >= 0 { _ = writeAll(data, to: fd) }
            closeOnQueue()
        }
    }

    /// Takes responsibility for answering. False if the app took too long and the hook was let go.
    public func claim() -> Bool {
        queue.sync {
            claimed = true
            return fd >= 0
        }
    }

    /// Lets the hook go unless `claim()` comes in time, so a hung app can't hold up an agent.
    func releaseUnlessClaimed(within seconds: TimeInterval) {
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, !claimed else { return }
            closeOnQueue()
        }
    }

    /// Closes without an answer, so the agent's own prompt decides.
    public func release() {
        queue.async { [self] in closeOnQueue() }
    }

    /// Calls `handler` once if the hook goes away before it was answered (Claude Code kills it on Esc).
    public func onClose(_ handler: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            guard fd >= 0, closeWatch == nil else { return }
            let fd = self.fd
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in
                // The hook has nothing more to say, so "readable" means it closed. Stray bytes are read and ignored.
                var buffer = [UInt8](repeating: 0, count: 256)
                let count = recv(fd, &buffer, buffer.count, MSG_DONTWAIT)
                if count > 0 || (count < 0 && (errno == EAGAIN || errno == EINTR)) { return }
                guard let self, self.fd >= 0 else { return }
                closeOnQueue()
                handler()
            }
            source.setCancelHandler { Darwin.close(fd) }
            closeWatch = source
            source.resume()
        }
    }

    private func closeOnQueue() {
        guard fd >= 0 else { return }
        if let closeWatch {
            closeWatch.cancel()
            self.closeWatch = nil
        } else {
            Darwin.close(fd)
        }
        fd = -1
    }
}

/// Writes every byte, or returns false.
func writeAll(_ data: Data, to fd: Int32) -> Bool {
    data.withUnsafeBytes { buffer in
        var offset = 0
        while offset < buffer.count {
            let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
            if written < 0, errno == EINTR { continue }
            guard written > 0 else { return false }
            offset += written
        }
        return true
    }
}
