import Foundation
import Testing
@testable import TetherCore

/// Subagent conversations roll up into their root (plan decision 6; docs/antigravity-decisions.md B6). Sequences
/// follow the M4 recordings: the child gets its own SessionStart and Stop with the parent's id as rootConversationId.
@MainActor
@Suite struct SessionRollUpTests {
    let clock = TestClock()
    static let rootKey = SessionKey(agent: "antigravity", id: "root")

    func makeStore() -> SessionStore {
        let clock = self.clock
        return SessionStore(liveness: FakeLiveness(), now: { clock.now })
    }

    func root(_ kind: TetherEvent.Kind, outcome: TetherEvent.Outcome? = nil) -> TetherEvent {
        clock.advance(by: 0.1)
        return makeEvent(kind, session: "root", agent: "antigravity", at: clock.now, outcome: outcome)
    }

    func child(_ kind: TetherEvent.Kind, id: String = "child", attention: TetherEvent.Attention? = nil,
               tool: TetherEvent.Tool? = nil) -> TetherEvent {
        clock.advance(by: 0.1)
        return makeEvent(kind, session: id, agent: "antigravity", at: clock.now, attention: attention, tool: tool,
                         parent: "root")
    }

    static let background = TetherEvent.Outcome(reason: "NO_TOOL_CALL", backgroundWork: true)

    @Test("A subagent isn't listed on its own; its root is")
    func childHidden() {
        let store = makeStore()
        store.apply(root(.turnStarted))
        store.apply(child(.sessionStarted))
        store.apply(child(.turnStarted))
        #expect(store.sortedSessions.map(\.key) == [Self.rootKey])
    }

    @Test("A subagent whose root Tether never saw is listed on its own")
    func orphanListed() {
        let store = makeStore()
        store.apply(child(.turnStarted))
        #expect(store.sortedSessions.map(\.key.id) == ["child"])
    }

    @Test("A subagent waiting on the user shows on its root's row, guess flag included")
    func childAttentionBubblesUp() {
        let store = makeStore()
        store.apply(root(.turnFinished, outcome: Self.background))
        store.apply(child(.toolStarted))
        store.apply(child(.attentionPermission, attention: .init(reason: .permission, confidence: .inferred)))
        let row = store.sortedSessions.first
        #expect(row?.key == Self.rootKey)
        #expect(row?.state == .needsPermission)
        #expect(row?.attentionIsInferred == true)
        #expect(store.mostUrgentState == .needsPermission)
    }

    @Test("A subagent finishing doesn't alert while its root is still working")
    func childFinishedNoAlert() {
        let store = makeStore()
        store.apply(root(.turnStarted))
        store.apply(child(.turnStarted))
        store.apply(child(.turnFinished))
        #expect(store.sortedSessions.first?.state == .working)
        #expect(store.mostUrgentState == .working)
    }

    /// The M4 events up to the point the two runs differ: the parent invokes the subagent and stops with fullyIdle
    /// false; the child reads a file and reports back with send_message, which wakes the parent.
    func subagentStart(_ store: SessionStore) {
        for event in [
            root(.turnStarted), root(.toolStarted), root(.toolFinished),          // invoke_subagent
            child(.sessionStarted), child(.turnStarted),
            root(.turnStarted), root(.turnFinished, outcome: Self.background),
            child(.toolStarted), child(.toolFinished), child(.turnStarted),      // read_file
            child(.toolStarted), child(.toolFinished),                            // send_message
            root(.turnStarted), child(.turnStarted),                              // the message wakes the parent
        ] { store.apply(event) }
    }

    @Test("App run: the parent's last Stop is fullyIdle false and the child stops after it, so the row finishes then")
    func appRunFinishes() {
        let store = makeStore()
        subagentStart(store)
        store.apply(root(.turnFinished, outcome: Self.background))
        #expect(store.sortedSessions.first?.state == .working)

        store.apply(child(.turnFinished))
        #expect(store.sortedSessions.first?.state == .finished(error: nil))
    }

    @Test("CLI and IDE runs: the child stops first, then the parent with fullyIdle true; no early finished")
    func cliRunFinishesWithParent() {
        let store = makeStore()
        subagentStart(store)
        store.apply(child(.turnFinished))
        #expect(store.sortedSessions.first?.state == .working)

        store.apply(root(.turnFinished))
        #expect(store.sortedSessions.first?.state == .finished(error: nil))
    }

    @Test("A parent waiting on background work with no subagents (an async command) keeps working")
    func asyncCommandKeepsWorking() {
        let store = makeStore()
        store.apply(root(.toolStarted))
        store.apply(root(.turnFinished, outcome: Self.background))
        #expect(store.sortedSessions.first?.state == .working)
    }

    @Test("A subagent that's still running keeps its parent working, even if another has finished")
    func runningChildKeepsWorking() {
        let store = makeStore()
        store.apply(root(.turnFinished, outcome: Self.background))
        store.apply(child(.turnStarted, id: "a"))
        store.apply(child(.turnStarted, id: "b"))
        store.apply(child(.turnFinished, id: "a"))
        #expect(store.sortedSessions.first?.state == .working)
        store.apply(child(.turnFinished, id: "b"))
        #expect(store.sortedSessions.first?.state == .finished(error: nil))
    }

    @Test("Marking a root as seen also clears its subagents' finished state")
    func markSeenCascades() {
        let store = makeStore()
        subagentStart(store)
        store.apply(child(.turnFinished))
        store.apply(root(.turnFinished))

        store.markSeen(Self.rootKey)

        #expect(store.sessions[Self.rootKey]?.state == .idle)
        #expect(store.sessions[SessionKey(agent: "antigravity", id: "child")]?.state == .idle)
    }
}
