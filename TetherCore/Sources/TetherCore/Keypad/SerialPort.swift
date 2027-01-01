import Darwin
import Foundation

/// An open serial port. Any error means the device is gone, stuck or in use: close the port and look for it again.
///
/// It never touches the DTR and RTS lines, because turning them off restarts the keypad.
final class SerialPort {
    struct Failure: Error {
        var call: String
        var code: Int32
    }

    let fd: Int32

    /// `TIOCEXCL` from sys/ttycom.h, `_IO('t', 13)`: a macro Swift can't import.
    private static let exclusive: UInt = 0x2000_740D

    init(path: String) throws {
        // O_CLOEXEC: Tether runs osascript, which mustn't inherit the port and keep it open.
        fd = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Failure(call: "open", code: errno) }
        do {
            // Another program then gets "busy" instead of reading half of each message.
            try check(ioctl(fd, Self.exclusive), "ioctl")
            var settings = termios()
            try check(tcgetattr(fd, &settings), "tcgetattr")
            cfmakeraw(&settings)
            try check(tcsetattr(fd, TCSANOW, &settings), "tcsetattr")
        } catch {
            close(fd)
            throw error
        }
    }

    /// Throws away what the device hasn't read: closing would otherwise wait for a stuck one.
    func closePort() {
        tcflush(fd, TCIOFLUSH)
        close(fd)
    }

    /// Writes everything, or fails once the device hasn't taken any more by the timeout.
    func write(_ data: Data, timeout: Duration) throws {
        let deadline = ContinuousClock.now + timeout
        var rest = data[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                rest = rest.dropFirst(count)
                continue
            }
            guard count < 0, errno == EAGAIN || errno == EINTR else { throw Failure(call: "write", code: errno) }
            let left = ContinuousClock.now.duration(to: deadline)
            guard left > .zero else { throw Failure(call: "write", code: ETIMEDOUT) }
            var poller = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            _ = poll(&poller, 1, left.pollMilliseconds)
        }
    }

    /// What has arrived. Call it when `poll` says there's something, so no bytes means the device is gone.
    func read() throws -> Data {
        var buffer = [UInt8](repeating: 0, count: 4_096)
        let count = Darwin.read(fd, &buffer, buffer.count)
        if count > 0 { return Data(buffer[0..<count]) }
        if count < 0, errno == EAGAIN || errno == EINTR { return Data() }
        throw Failure(call: "read", code: count == 0 ? ENXIO : errno)
    }

    private func check(_ result: Int32, _ call: String) throws {
        if result < 0 { throw Failure(call: call, code: errno) }
    }
}

extension Duration {
    /// Rounded up, so a wait doesn't end just before its deadline and spin.
    var pollMilliseconds: Int32 { Int32(max(0, (self / .milliseconds(1)).rounded(.up))) }
}
