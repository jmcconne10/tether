import Darwin
import Foundation
import Testing
@testable import TetherCore

/// The hook's end of a waiting connection.
private final class FakeHook {
    let connection: HookConnection
    private var fd: Int32
    init() {
        var ends: [Int32] = [0, 0]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        connection = HookConnection(fd: ends[0])
        fd = ends[1]
    }
    deinit { hangUp() }
    func hangUp() { if fd >= 0 { close(fd) }; fd = -1 }

    /// What the hook would print: the answer, "" if let go without one, or nil if still waiting.
    func output(waitingUpTo ms: Int32 = 2000) -> String? {
        var poller = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&poller, 1, ms) == 1 else { return nil }
        var buffer = [UInt8](repeating: 0, count: 1024)
        return String(decoding: buffer[0..<max(0, read(fd, &buffer, 1024))], as: UTF8.self)
    }
    var isWaiting: Bool { output(waitingUpTo: 50) == nil }
}

// M9 plan, decisions 1, 3, 8 and 9.
@MainActor
@Suite struct PermissionRepliesTests {
    let clock = TestClock()
    let store: SessionStore
    let replies: PermissionReplies

    init() {
        let clock = self.clock
        store = SessionStore(liveness: FakeLiveness(), now: { clock.now })
        replies = PermissionReplies(store: store, now: { clock.now }) { decision, event in
            Data("\(decision.rawValue) \(event.session.id)".utf8)
        }
    }

    func ask(_ session: String) -> TetherEvent {
        makeEvent(.attentionPermission, session: session, at: clock.now, tool: .init(name: "Bash"),
                  request: .init(id: UUID(), options: [.allow, .deny], detail: "ls"), toolInput: .object([:]))
    }

    func open(_ session: String) -> [Session.OpenRequest] {
        store.sessions[SessionKey(agent: "claude-code", id: session)]?.openRequests ?? []
    }

    @Test("Each answer reaches the hook that asked, and only that one")
    func answersReachTheirHook() throws {
        let a = FakeHook(), b = FakeHook()
        #expect(replies.apply(ask("a"), connection: a.connection).count == 1)
        replies.apply(ask("b"), connection: b.connection)

        replies.answer(try #require(open("b").first).id, with: .deny)
        #expect(b.output() == "deny b")
        #expect(a.isWaiting)
        replies.answer(try #require(open("a").first).id, with: .allow)
        #expect(a.output() == "allow a")
        #expect(store.sessions.values.allSatisfy { $0.state == .working })
    }

    @Test("Without a connection to answer on, the session alerts but offers nothing")
    func noConnectionNoButtons() {
        #expect(replies.apply(ask("a"), connection: nil).count == 1)
        #expect(open("a").isEmpty)
    }

    @Test("A request that ends any other way lets its hook go without an answer")
    func endedRequestReleasesHook() {
        let hook = FakeHook()
        replies.apply(ask("a"), connection: hook.connection)
        #expect(hook.isWaiting)
        replies.apply(makeEvent(.sessionEnded, session: "a"), connection: nil)
        #expect(hook.output() == "")
    }

    @Test("Tether stops waiting after its timeout, and the session still needs permission")
    func requestExpires() {
        let hook = FakeHook()
        replies.apply(ask("a"), connection: hook.connection)
        clock.advance(by: 569)
        replies.sweep()
        #expect(hook.isWaiting)
        clock.advance(by: 1)
        replies.sweep()
        #expect(hook.output() == "")
        #expect(open("a").isEmpty)
        #expect(store.mostUrgentState == .needsPermission)
    }

    @Test("The hook going away takes its buttons with it")
    func hookGoneRemovesButtons() async {
        let hook = FakeHook()
        replies.apply(ask("a"), connection: hook.connection)
        #expect(open("a").count == 1)
        hook.hangUp()
        let deadline = ContinuousClock.now + .seconds(2)
        while !open("a").isEmpty, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(open("a").isEmpty)
    }

    @Test("Turning the feature off lets every hook go")
    func releaseAll() {
        let hook = FakeHook()
        replies.apply(ask("a"), connection: hook.connection)
        replies.releaseAll()
        #expect(hook.output() == "")
        #expect(open("a").isEmpty)
    }
}
