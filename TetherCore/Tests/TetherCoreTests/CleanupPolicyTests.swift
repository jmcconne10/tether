import Foundation
import Testing
@testable import TetherCore

/// Per-agent cleanup (plan decision 7; docs/antigravity-decisions.md D1, D2). Antigravity has no session-end hook, the
/// App's agent process (language_server) outlives every conversation, and cancelling a turn sends no hook at all.
@MainActor
@Suite struct CleanupPolicyTests {
    let clock = TestClock()

    func makeStore(alive: Set<Int32>) -> SessionStore {
        let clock = self.clock
        return SessionStore(liveness: FakeLiveness(alive: alive), idleTimeout: 3600, now: { clock.now },
                            cleanupPolicies: ["antigravity": .antigravity])
    }

    func event(_ kind: TetherEvent.Kind, agent: String = "antigravity", pid: Int32 = 42) -> TetherEvent {
        makeEvent(kind, session: "s", agent: agent, at: clock.now, agentPID: pid)
    }

    @Test("Antigravity: a live agent process doesn't keep a quiet session past the idle timeout; Claude's does")
    func liveProcessNotEnough() {
        let store = makeStore(alive: [42])
        store.apply(event(.turnFinished))
        store.apply(event(.turnFinished, agent: "claude-code"))
        clock.advance(by: 3601)
        store.sweep()
        #expect(store.sessions.keys.map(\.agent) == ["claude-code"])
    }

    @Test("Antigravity: a dead agent process still removes the session at once")
    func deadProcessRemoves() {
        let store = makeStore(alive: [])
        store.apply(event(.turnFinished))
        store.sweep()
        #expect(store.sessions.isEmpty)
    }

    @Test("Antigravity: working with no event for 10 minutes goes back to idle (a cancel sends no hook)")
    func staleWorkingGoesIdle() {
        let store = makeStore(alive: [42])
        store.apply(event(.turnStarted))
        store.apply(event(.turnStarted, agent: "claude-code"))
        clock.advance(by: 599)
        store.sweep()
        #expect(store.sessions[SessionKey(agent: "antigravity", id: "s")]?.state == .working)

        clock.advance(by: 2)
        store.sweep()
        #expect(store.sessions[SessionKey(agent: "antigravity", id: "s")]?.state == .idle)
        #expect(store.sessions[SessionKey(agent: "claude-code", id: "s")]?.state == .working)
    }

    @Test("The stale timeout only touches working: an alert waiting on the user stays", arguments: [
        TetherEvent.Kind.turnFinished, .attentionInput,
    ])
    func staleLeavesAlerts(kind: TetherEvent.Kind) {
        let store = makeStore(alive: [42])
        store.apply(event(kind))
        let before = store.sessions.values.first?.state
        clock.advance(by: 1200)
        store.sweep()
        #expect(store.sessions.values.first?.state == before)
    }
}
