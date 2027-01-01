import Foundation
import Synchronization
import Testing
@testable import TetherCore

/// Stands in for kill(pid, 0): a PID is alive if it's in the set.
struct FakeLiveness: ProcessLiveness {
    var alive: Set<Int32> = []
    func isAlive(pid: Int32) -> Bool { alive.contains(pid) }
}

/// A clock the test moves by hand.
final class TestClock: Sendable {
    private let current = Mutex(Date(timeIntervalSince1970: 1_000))
    var now: Date { current.withLock { $0 } }
    func advance(by seconds: TimeInterval) { current.withLock { $0 += seconds } }
}

@MainActor
@Suite struct SessionStoreTests {
    let clock = TestClock()

    func makeStore(alive: Set<Int32> = [], idleTimeout: TimeInterval = 3600) -> SessionStore {
        let clock = self.clock
        return SessionStore(liveness: FakeLiveness(alive: alive), idleTimeout: idleTimeout, now: { clock.now })
    }

    @Test("Sessions are kept apart by agent and session id; later events update the same session")
    func keysSessionsSeparately() {
        let store = makeStore()

        store.apply(makeEvent(.turnStarted, session: "a", cwd: "/Users/dev/projects/one"))
        store.apply(makeEvent(.turnStarted, session: "b", cwd: "/Users/dev/projects/two"))
        store.apply(makeEvent(.turnStarted, session: "a", agent: "antigravity"))
        store.apply(makeEvent(.turnFinished, session: "a", cwd: nil))

        #expect(store.sessions.count == 3)
        #expect(store.sessions[SessionKey(agent: "claude-code", id: "a")]?.state == .finished(error: nil))
        #expect(store.sessions[SessionKey(agent: "claude-code", id: "a")]?.projectName == "one")
        #expect(store.sessions[SessionKey(agent: "claude-code", id: "b")]?.state == .working)
        #expect(store.sessions[SessionKey(agent: "antigravity", id: "a")]?.state == .working)
    }

    @Test("A session is found by its written key until it ends, even when its id contains a colon")
    func findsByID() {
        let store = makeStore()
        store.apply(makeEvent(.turnStarted, session: "a:b"))
        store.apply(makeEvent(.turnStarted, session: "other"))

        #expect(store.key(forID: "claude-code:a:b") == SessionKey(agent: "claude-code", id: "a:b"))
        store.apply(makeEvent(.sessionEnded, session: "a:b"))
        #expect(store.key(forID: "claude-code:a:b") == nil)
    }

    @Test("session.ended removes the session; an end for an unknown session adds nothing")
    func sessionEndedRemoves() {
        let store = makeStore()
        store.apply(makeEvent(.turnStarted, session: "a"))

        store.apply(makeEvent(.sessionEnded, session: "a"))
        store.apply(makeEvent(.sessionEnded, session: "never-seen"))

        #expect(store.sessions.isEmpty)
    }

    @Test("Mark as seen clears one finished session; Mark All clears every finished session")
    func markSeen() {
        let store = makeStore()
        store.apply(makeEvent(.turnFinished, session: "a"))
        store.apply(makeEvent(.turnFinished, session: "b"))
        store.apply(makeEvent(.turnFinished, session: "c"))
        store.apply(makeEvent(.attentionPermission, session: "d"))

        store.markSeen(SessionKey(agent: "claude-code", id: "a"))
        #expect(store.sessions[SessionKey(agent: "claude-code", id: "a")]?.state == .idle)
        #expect(store.sessions[SessionKey(agent: "claude-code", id: "b")]?.state == .finished(error: nil))

        store.markAllSeen()
        #expect(store.sessions[SessionKey(agent: "claude-code", id: "b")]?.state == .idle)
        #expect(store.sessions[SessionKey(agent: "claude-code", id: "c")]?.state == .idle)
        #expect(store.sessions[SessionKey(agent: "claude-code", id: "d")]?.state == .needsPermission)
    }

    @Test("The most urgent state wins: permission, input, finished, working, idle")
    func mostUrgent() {
        let store = makeStore()
        #expect(store.mostUrgentState == nil)

        store.apply(makeEvent(.sessionStarted, session: "idle"))
        #expect(store.mostUrgentState == .idle)
        store.apply(makeEvent(.turnStarted, session: "working"))
        #expect(store.mostUrgentState == .working)
        store.apply(makeEvent(.turnFinished, session: "finished"))
        #expect(store.mostUrgentState == .finished(error: nil))
        store.apply(makeEvent(.attentionInput, session: "input"))
        #expect(store.mostUrgentState == .needsInput)
        store.apply(makeEvent(.attentionPermission, session: "permission"))
        #expect(store.mostUrgentState == .needsPermission)
    }

    @Test("The session list is sorted most urgent first, then most recent first")
    func sortedList() {
        let store = makeStore()
        let t = Date(timeIntervalSince1970: 1_000)
        store.apply(makeEvent(.turnStarted, session: "old-working", at: t))
        store.apply(makeEvent(.turnStarted, session: "new-working", at: t + 10))
        store.apply(makeEvent(.attentionPermission, session: "permission", at: t + 1))
        store.apply(makeEvent(.sessionStarted, session: "idle", at: t + 20))

        #expect(store.sortedSessions.map(\.key.id) == ["permission", "new-working", "old-working", "idle"])
    }

    @Test("Sweep removes dead and stale sessions and keeps live ones (docs/protocol.md §3, Cleanup)")
    func sweep() {
        let store = makeStore(alive: [200], idleTimeout: 3600)
        let start = clock.now
        store.apply(makeEvent(.turnFinished, session: "dead", at: start, agentPID: 100))
        store.apply(makeEvent(.turnFinished, session: "alive-old", at: start, agentPID: 200))
        store.apply(makeEvent(.turnFinished, session: "no-pid-stale", at: start))
        store.apply(makeEvent(.turnFinished, session: "no-pid-recent", at: start + 3000))

        clock.advance(by: 3601)
        store.sweep()

        #expect(Set(store.sessions.keys.map(\.id)) == ["alive-old", "no-pid-recent"])
    }

    @Test("A session without a PID survives right up to the idle timeout")
    func sweepAtTimeoutBoundary() {
        let store = makeStore(idleTimeout: 3600)
        store.apply(makeEvent(.turnFinished, session: "a", at: clock.now))

        clock.advance(by: 3600)
        store.sweep()

        #expect(store.sessions.count == 1)
    }

    // Moved unchanged from M1's AppStateTests.
    @Test("A listener failure is reported in words; another running copy gets its own message")
    func listenerFailureIsDescribed() {
        let alreadyRunning = makeStore()
        alreadyRunning.reportListenerFailure(SocketListener.StartError.alreadyRunning)
        #expect(alreadyRunning.listenerProblem == "Another copy of Tether is already running.")

        let other = makeStore()
        other.reportListenerFailure(SocketListener.StartError.system(call: "bind", errno: EACCES))
        #expect(other.listenerProblem == "Can't listen for hooks (bind failed: Permission denied).")
    }

    @Test("Events from non-interactive (headless) sessions are ignored")
    func ignoresHeadlessSessions() {
        let store = SessionStore(liveness: FakeLiveness(alive: []))
        var event = makeEvent(.turnFinished, session: "headless")
        event.session.interactive = false
        store.apply(event)
        #expect(store.sessions.isEmpty)
    }
}
