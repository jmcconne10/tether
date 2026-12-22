import Foundation
import Synchronization
import Testing
@testable import TetherCore

/// A unique, short socket path for one test. Short matters: sun_path holds at most 103 bytes, and $TMPDIR
/// alone is about 50. The folder isn't created here; the listener must create it.
func makeSocketPath() -> String {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tt-\(UUID().uuidString.prefix(8))")
    return folder.appendingPathComponent("t.sock").path
}

func removeFolder(of socketPath: String) {
    try? FileManager.default.removeItem(atPath: (socketPath as NSString).deletingLastPathComponent)
}

/// Connects to the socket the way `nc -U` does: write the payload, then close.
private func send(_ text: String, to path: String) throws {
    let fd = try #require(connectToUnixSocket(path: path))
    defer { close(fd) }
    let bytes = Array(text.utf8)
    #expect(write(fd, bytes, bytes.count) == bytes.count)
}

/// Collects messages the listener delivers on its own queue, so a test can wait for them.
final class Inbox: Sendable {
    private let messages = Mutex<[String]>([])

    func add(_ data: Data) { messages.withLock { $0.append(String(decoding: data, as: UTF8.self)) } }

    /// Waits until at least `count` messages have arrived or the timeout passes, then returns what arrived.
    /// A timeout makes a broken listener fail the test instead of hanging the run.
    func wait(for count: Int, timeout: Duration = .seconds(2)) async -> [String] {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            let received = messages.withLock { $0 }
            if received.count >= count { return received }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return messages.withLock { $0 }
    }
}

/// Leaves a socket file behind with nothing listening, the way a crashed Tether would.
private func makeStaleSocket(at path: String) throws {
    try FileManager.default.createDirectory(
        atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    let address = try #require(UnixSocketAddress.make(path: path))
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    #expect(UnixSocketAddress.withSockaddr(address) { bind(fd, $0, $1) } == 0)
    close(fd)  // closed without unlink(): the file stays, but nobody is listening
}

/// Permission bits (e.g. 0o700) of a file, without following symlinks.
private func permissions(_ path: String) -> mode_t? {
    var info = stat()
    guard lstat(path, &info) == 0 else { return nil }
    return info.st_mode & 0o777
}

@Suite struct SocketListenerTests {
    @Test("A socket path longer than macOS allows is rejected")
    func pathTooLongIsRejected() {
        // sun_path in <sys/un.h> is 104 bytes on macOS, including the trailing NUL.
        let path = "/tmp/" + String(repeating: "x", count: 120) + ".sock"
        let listener = SocketListener(path: path) { _ in }

        #expect(throws: SocketListener.StartError.pathTooLong) { try listener.start() }
    }

    @Test("start() creates the folder as 0700 and the socket as 0600")
    func startCreatesFolderAndSocketWithPrivatePermissions() throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let listener = SocketListener(path: path) { _ in }
        defer { listener.stop() }

        try listener.start()

        #expect(permissions((path as NSString).deletingLastPathComponent) == 0o700)
        #expect(permissions(path) == 0o600)
    }

    @Test("The bytes a client sends are delivered unchanged")
    func deliversMessage() async throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let inbox = Inbox()
        let listener = SocketListener(path: path) { inbox.add($0) }
        defer { listener.stop() }
        try listener.start()

        try send(#"{"session_id": "abc123", "hook_event_name": "Stop", "stop_hook_active": false}"#, to: path)

        let received = await inbox.wait(for: 1)
        #expect(received == [#"{"session_id": "abc123", "hook_event_name": "Stop", "stop_hook_active": false}"#])
    }

    // Decoding and dropping junk is HookPipeline's job; the listener passes everything through.
    @Test("Non-JSON bytes are passed through too, and the listener keeps working")
    func nonJSONIsPassedThrough() async throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let inbox = Inbox()
        let listener = SocketListener(path: path) { inbox.add($0) }
        defer { listener.stop() }
        try listener.start()

        try send("not json at all", to: path)
        _ = await inbox.wait(for: 1)
        try send(#"{"hook_event_name": "UserPromptSubmit"}"#, to: path)

        let received = await inbox.wait(for: 2)
        #expect(received == ["not json at all", #"{"hook_event_name": "UserPromptSubmit"}"#])
    }

    @Test("A stale socket file left by a crash is replaced")
    func staleSocketIsReplaced() async throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        try makeStaleSocket(at: path)
        let inbox = Inbox()
        let listener = SocketListener(path: path) { inbox.add($0) }
        defer { listener.stop() }

        try listener.start()
        try send(#"{"hook_event_name": "Stop"}"#, to: path)

        let received = await inbox.wait(for: 1)
        #expect(received == [#"{"hook_event_name": "Stop"}"#])
    }

    @Test("start() refuses to take over a socket another listener is using, and leaves that listener working")
    func liveSocketIsNotTakenOver() async throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let inbox = Inbox()
        let first = SocketListener(path: path) { inbox.add($0) }
        defer { first.stop() }
        try first.start()
        let second = SocketListener(path: path) { _ in }

        #expect(throws: SocketListener.StartError.alreadyRunning) { try second.start() }
        try send(#"{"hook_event_name": "Stop"}"#, to: path)
        let received = await inbox.wait(for: 1)
        #expect(received == [#"{"hook_event_name": "Stop"}"#])
    }

    // M1 handoff worried a second start() would leak the first socket.
    @Test("Calling start() twice on the same listener is a no-op that keeps it working")
    func secondStartIsNoOp() async throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let inbox = Inbox()
        let listener = SocketListener(path: path) { inbox.add($0) }
        defer { listener.stop() }
        try listener.start()

        try listener.start()
        try send(#"{"hook_event_name": "Stop"}"#, to: path)

        let received = await inbox.wait(for: 1)
        #expect(received == [#"{"hook_event_name": "Stop"}"#])
    }

    @Test("A non-socket file at the socket path is left untouched and start() fails")
    func nonSocketFileIsLeftAlone() throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data("keep me".utf8).write(to: URL(fileURLWithPath: path))
        let listener = SocketListener(path: path) { _ in }
        defer { listener.stop() }

        #expect(throws: SocketListener.StartError.notASocket) { try listener.start() }
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Data("keep me".utf8))
    }

    @Test("stop() removes the socket file so hooks fail fast")
    func stopRemovesSocketFile() throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let listener = SocketListener(path: path) { _ in }
        try listener.start()

        listener.stop()

        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test("An existing folder with loose permissions is tightened to 0700")
    func existingFolderIsTightened() throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let listener = SocketListener(path: path) { _ in }
        defer { listener.stop() }

        try listener.start()

        #expect(permissions(folder) == 0o700)
    }

    @Test("The largest payload the helper sends gets through, not just small ones")
    func largestPayloadArrives() async throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let inbox = Inbox()
        let listener = SocketListener(path: path) { inbox.add($0) }
        try listener.start()
        defer { listener.stop() }
        let shell = #"{"a":""}"#
        let payload = #"{"a":"\#(String(repeating: "x", count: HookHelper.maxPayloadBytes - shell.utf8.count))"}"#
        let envelope = try #require(HookHelper.envelope(agent: "claude-code", payload: Data(payload.utf8),
                                                        host: HostInfo(), receivedAt: Date()))

        UnixSocketSender().send(envelope, toSocketAt: path)

        #expect(await inbox.wait(for: 1).first?.utf8.count == envelope.count)
    }

    @Test("Connections from the same user are allowed; other users, including root, are not")
    func onlySameUserIsAllowed() {
        #expect(isAllowedPeer(peerUID: 501, ownUID: 501))
        #expect(!isAllowedPeer(peerUID: 502, ownUID: 501))
        #expect(!isAllowedPeer(peerUID: 0, ownUID: 501))
    }
}
