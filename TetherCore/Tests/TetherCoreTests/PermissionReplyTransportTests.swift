import Darwin
import Foundation
import Synchronization
import Testing
@testable import TetherCore

/// A hook that waits for an answer (M9 plan, decision 1): helper side and app side over a real socket.
@Suite struct PermissionReplyTransportTests {
    /// Runs the blocking request off the test's thread.
    func request(_ text: String, to path: String, timeout: TimeInterval = 5) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: UnixSocketSender().request(Data(text.utf8), toSocketAt: path,
                                                                          timeout: timeout))
            }
        }
    }

    @Test("A waiting hook gets the reply on its own connection, and the message arrives without its terminator")
    func replyOnSameConnection() async throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let listener = SocketListener(path: path, onMessage: { data, connection in
            connection?.reply(Data("re: ".utf8) + data)
        })
        try listener.start()
        defer { listener.stop() }

        async let first = request("one", to: path)
        async let second = request("two", to: path)
        #expect(await first == Data("re: one".utf8))
        #expect(await second == Data("re: two".utf8))
    }

    @Test("A request nobody keeps is let go at once, without an answer")
    func unansweredRequestIsReleased() async throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let listener = SocketListener(path: path, onMessage: { _, _ in })
        try listener.start()
        defer { listener.stop() }

        let start = ContinuousClock.now
        #expect(await request("one", to: path, timeout: 10) == nil)
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test("The helper stops waiting when its time is up")
    func helperTimesOut() async throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let kept = Mutex<[HookConnection]>([])
        let listener = SocketListener(path: path, onMessage: { _, connection in
            kept.withLock { $0.append(connection!) }
        })
        try listener.start()
        defer { listener.stop() }
        #expect(await request("one", to: path, timeout: 0.1) == nil)
        #expect(kept.withLock { $0.count } == 1)
    }

    @Test("The app hears when a waiting hook goes away, but not when it answered")
    func hookGoingAwayIsNoticed() async throws {
        var ends: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        let inbox = Inbox()
        let connection = HookConnection(fd: ends[0])
        connection.onClose { inbox.add(Data("closed".utf8)) }
        close(ends[1])
        #expect(await inbox.wait(for: 1) == ["closed"])

        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        let answered = HookConnection(fd: ends[0])
        answered.onClose { inbox.add(Data("wrong".utf8)) }
        answered.reply(Data("x".utf8))
        var buffer = [UInt8](repeating: 0, count: 8)
        #expect(read(ends[1], &buffer, 8) == 1)
        #expect(read(ends[1], &buffer, 8) == 0)  // closed after the answer
        close(ends[1])
        #expect(await inbox.wait(for: 2, timeout: .milliseconds(100)) == ["closed"])
    }

    @Test("A request the app doesn't pick up in time is let go; one it picked up is kept")
    func hungAppLetsGo() async throws {
        var ends: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        let late = HookConnection(fd: ends[0])
        late.releaseUnlessClaimed(within: 0.02)
        var poller = pollfd(fd: ends[1], events: Int16(POLLIN), revents: 0)
        #expect(poll(&poller, 1, 2000) == 1)  // readable: the app's end closed
        #expect(!late.claim())
        close(ends[1])

        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        let claimed = HookConnection(fd: ends[0])
        claimed.releaseUnlessClaimed(within: 0.02)
        #expect(claimed.claim())
        poller = pollfd(fd: ends[1], events: Int16(POLLIN), revents: 0)
        #expect(poll(&poller, 1, 100) == 0)
        close(ends[1])
    }
}
