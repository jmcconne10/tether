import Foundation
import Testing
@testable import TetherCore

/// When the store reports that a session has started needing the user (docs/protocol.md §3, "Alert?").
@MainActor
@Suite struct AttentionAlertTests {
    let clock = TestClock()

    func makeStore() -> SessionStore {
        let clock = self.clock
        return SessionStore(liveness: FakeLiveness(), now: { clock.now })
    }

    @Test("Finishing a turn alerts once; starting one, or repeating the same state, doesn't")
    func finishAlertsOnce() {
        let store = makeStore()

        #expect(store.apply(makeEvent(.turnStarted)).isEmpty)
        #expect(store.apply(makeEvent(.turnFinished)).map(\.session.state) == [.finished(error: nil)])
        #expect(store.apply(makeEvent(.turnFinished)).isEmpty)
    }

    @Test("A guessed approval wait alerts once, when its deadline passes, and is marked as a guess")
    func guessAlertsOnce() {
        let store = makeStore()
        let tool = TetherEvent.Tool(name: "run_command", inferApprovalAfterMs: 6_000)
        store.apply(makeEvent(.toolStarted, agent: "antigravity", tool: tool))

        #expect(store.fireDueApprovalWaits().isEmpty)
        clock.advance(by: 6)
        let alerts = store.fireDueApprovalWaits()

        #expect(alerts.map(\.session.state) == [.needsPermission])
        #expect(alerts.map(\.session.attentionIsInferred) == [true])
        #expect(store.fireDueApprovalWaits().isEmpty)
    }

    /// Recorded Claude Code payloads in the order they arrived (docs/protocol.md §4): the later hooks in each list
    /// report a wait that has already alerted.
    @Test("Each recorded Claude wait alerts once, however many hooks report it", arguments: [
        (["PreToolUse-Bash", "PermissionRequest-Bash", "Notification-permission_prompt"], SessionState.needsPermission),
        (["PreToolUse-AskUserQuestion", "PermissionRequest-AskUserQuestion", "Notification-permission_prompt-for-question"],
         .needsInput),
        (["UserPromptSubmit", "Stop", "SubagentStop-internal", "Notification-idle_prompt"], .finished(error: nil)),
    ])
    func recordedClaudeWaits(fixtures: [String], expected: SessionState) throws {
        let store = makeStore()
        var states: [SessionState] = []
        for name in fixtures {
            // One session for all: the fixtures were recorded in different ones.
            guard var event = ClaudeCodeAdapter().normalize(try Fixture.envelope("claude-code", name), id: UUID(),
                                                            now: clock.now) else { continue }
            event.session.id = "s1"
            states += store.apply(event).map(\.session.state)
        }
        #expect(states == [expected])
    }

    @Test("A subagent's question alerts as its root's row; a subagent finishing doesn't alert")
    func subagentAlertsAsRoot() {
        let store = makeStore()
        store.apply(makeEvent(.turnStarted, session: "root", agent: "antigravity"))
        store.apply(makeEvent(.turnStarted, session: "child", agent: "antigravity", parent: "root"))

        let question = store.apply(makeEvent(.attentionInput, session: "child", agent: "antigravity", parent: "root"))
        #expect(question.map(\.session.key.id) == ["root"])
        #expect(question.map(\.session.state) == [.needsInput])

        store.apply(makeEvent(.toolFinished, session: "child", agent: "antigravity", parent: "root"))
        #expect(store.apply(makeEvent(.turnFinished, session: "child", agent: "antigravity", parent: "root")).isEmpty)
    }

    @Test("Only the session that changed alerts, and a new turn after one was seen alerts again")
    func alertsPerSessionAndTurn() {
        let store = makeStore()
        store.apply(makeEvent(.attentionPermission, session: "other"))
        store.apply(makeEvent(.turnFinished, session: "a"))
        store.markAllSeen()

        store.apply(makeEvent(.turnStarted, session: "a"))
        #expect(store.apply(makeEvent(.turnFinished, session: "a")).map(\.session.key.id) == ["a"])
    }

    @Test("A headless run, an interrupt and a stop with background work don't alert")
    func silentEvents() {
        let store = makeStore()
        var headless = makeEvent(.turnFinished, session: "headless")
        headless.session.interactive = false

        #expect(store.apply(headless).isEmpty)
        #expect(store.apply(makeEvent(.turnInterrupted)).isEmpty)
        #expect(store.apply(makeEvent(.turnFinished, outcome: .init(backgroundWork: true))).isEmpty)
    }
}
