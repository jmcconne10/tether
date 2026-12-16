import Darwin

/// Helpers for the C `sockaddr_un` struct that `bind()` and `connect()` take for Unix domain sockets.
enum UnixSocketAddress {
    /// Longest path that fits: `sun_path` is a fixed 104-byte C array on macOS, and one byte is the NUL terminator.
    static let maxPathLength = MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1

    /// Builds the address, or returns nil if the path doesn't fit.
    static func make(path: String) -> sockaddr_un? {
        let bytes = Array(path.utf8)
        guard bytes.count <= maxPathLength else { return nil }
        var address = sockaddr_un()  // zero-filled, so the byte after the path is already the NUL terminator
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    /// C's socket calls take a generic `sockaddr*` plus a length; this hands them our `sockaddr_un` that way.
    static func withSockaddr<T>(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}

/// Opens a connection to a Unix socket. Returns the file descriptor, or nil if nothing is listening there.
func connectToUnixSocket(path: String) -> Int32? {
    guard let address = UnixSocketAddress.make(path: path) else { return nil }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    let result = UnixSocketAddress.withSockaddr(address) { connect(fd, $0, $1) }
    guard result == 0 else {
        close(fd)
        return nil
    }
    return fd
}
