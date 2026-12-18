import Foundation
import Testing
@testable import TetherCore

/// The inferred "probably waiting for approval" alert (ADR 0003; docs/protocol.md §3). The adapter sets the delay on
/// tool.started (`tool.inferApprovalAfterMs`); the store turns silence past it into needsPermission, marked inferred.
@MainActor
@Suite struct ApprovalGuessTests {
    let clock = TestClock()
    static let key = SessionKey(agent: "antigravity", id: "c1")
    static let command = TetherEvent.Tool(name: "run_command", id: "call_1", inferApprovalAfterMs: 11_000)

    func makeStore() -> SessionStore {
        let clock = self.clock
        return SessionStore(liveness: FakeLiveness(), now: { clock.now })
    }

    func started(_ tool: TetherEvent.Tool = Self.command) -> TetherEvent {
        makeEvent(.toolStarted, session: "c1", agent: "antigravity", at: clock.now, tool: tool)
    }

    @Test("Silence past the tool's delay becomes needsPermission, marked as a guess; before it, still working")
    func guessAfterDelay() {
        let store = makeStore()
        store.apply(started())

        clock.advance(by: 10.9)
        store.fireDueApprovalWaits()
        #expect(store.sessions[Self.key]?.state == .working)
        #expect(store.nextApprovalDeadline == Date(timeIntervalSince1970: 1_011))

        clock.advance(by: 0.1)
        store.fireDueApprovalWaits()
        #expect(store.sessions[Self.key]?.state == .needsPermission)
        #expect(store.sessions[Self.key]?.attentionIsInferred == true)
        #expect(store.nextApprovalDeadline == nil)
    }

    func event(_ kind: TetherEvent.Kind, attention: TetherEvent.Attention? = nil,
               outcome: TetherEvent.Outcome? = nil) -> TetherEvent {
        makeEvent(kind, session: "c1", agent: "antigravity", at: clock.now, attention: attention, outcome: outcome)
    }

    @Test("Any later event in the session before the deadline cancels the guess", arguments: [
        TetherEvent.Kind.toolFinished, .turnFinished, .turnStarted, .attentionInput,
    ])
    func laterEventCancels(kind: TetherEvent.Kind) {
        let store = makeStore()
        store.apply(started())
        clock.advance(by: 5)
        store.apply(event(kind))
        let before = store.sessions[Self.key]?.state

        clock.advance(by: 60)
        store.fireDueApprovalWaits()
        #expect(store.nextApprovalDeadline == nil)
        #expect(store.sessions[Self.key]?.state == before)
        #expect(store.sessions[Self.key]?.attentionIsInferred == false)
    }

    @Test("An event in another session doesn't cancel this one's guess")
    func otherSessionDoesNotCancel() {
        let store = makeStore()
        store.apply(started())
        store.apply(makeEvent(.toolFinished, session: "c2", agent: "antigravity", at: clock.now))
        clock.advance(by: 11)
        store.fireDueApprovalWaits()
        #expect(store.sessions[Self.key]?.state == .needsPermission)
    }

    @Test("After a guess, approving (PostToolUse) or a deny's Stop clears it", arguments: [
        TetherEvent.Kind.toolFinished, .turnFinished,
    ])
    func guessClears(kind: TetherEvent.Kind) {
        let store = makeStore()
        store.apply(started())
        clock.advance(by: 11)
        store.fireDueApprovalWaits()
        store.apply(event(kind))
        #expect(store.sessions[Self.key]?.state != .needsPermission)
        #expect(store.sessions[Self.key]?.attentionIsInferred == false)
    }

    @Test("A reported permission request replaces a guess")
    func reportedReplacesGuess() {
        let store = makeStore()
        store.apply(started())
        clock.advance(by: 11)
        store.fireDueApprovalWaits()
        store.apply(event(.attentionPermission, attention: .init(reason: .permission, confidence: .reported)))
        #expect(store.sessions[Self.key]?.state == .needsPermission)
        #expect(store.sessions[Self.key]?.attentionIsInferred == false)
    }

    @Test("A guess fires once")
    func firesOnce() {
        let store = makeStore()
        store.apply(started())
        clock.advance(by: 11)
        store.fireDueApprovalWaits()
        store.markSeen(Self.key)  // doesn't clear needsPermission, but proves nothing re-fires below
        clock.advance(by: 30)
        store.fireDueApprovalWaits()
        #expect(store.nextApprovalDeadline == nil)
        #expect(store.sessions[Self.key]?.state == .needsPermission)
    }

    @Test("A started tool without a delay (Claude Code, ask_question) never becomes a guess")
    func noDelayNoGuess() {
        let store = makeStore()
        store.apply(started(.init(name: "Bash", id: "t1")))
        clock.advance(by: 3600)
        store.fireDueApprovalWaits()
        #expect(store.nextApprovalDeadline == nil)
        #expect(store.sessions[Self.key]?.state == .working)
    }

    @Test("The next deadline is the earliest across sessions")
    func earliestDeadline() {
        let store = makeStore()
        store.apply(started())                                                       // due at 1011
        store.apply(makeEvent(.toolStarted, session: "c2", agent: "antigravity", at: clock.now,
                              tool: .init(name: "run_command", id: "x", inferApprovalAfterMs: 6_000)))  // 1006
        #expect(store.nextApprovalDeadline == Date(timeIntervalSince1970: 1_006))
    }

    @Test("With the setting off, silence never becomes a guess")
    func settingOffNoGuess() {
        let store = makeStore()
        store.inferApprovalWaits = false
        store.apply(started())
        clock.advance(by: 3600)
        store.fireDueApprovalWaits()
        #expect(store.nextApprovalDeadline == nil)
        #expect(store.sessions[Self.key]?.state == .working)
    }

    @Test("Turning the setting off cancels pending guesses and takes back a showing one; reported alerts stay")
    func turningOffClears() {
        let store = makeStore()
        store.apply(started())
        clock.advance(by: 11)
        store.fireDueApprovalWaits()                         // c1 shows a guess
        store.apply(makeEvent(.toolStarted, session: "c2", agent: "antigravity", at: clock.now, tool: Self.command))
        store.apply(makeEvent(.attentionPermission, session: "c3", agent: "antigravity", at: clock.now,
                              attention: .init(reason: .permission, confidence: .reported)))

        store.inferApprovalWaits = false

        #expect(store.nextApprovalDeadline == nil)
        #expect(store.sessions[Self.key]?.state == .working)
        #expect(store.sessions[Self.key]?.attentionIsInferred == false)
        #expect(store.sessions[SessionKey(agent: "antigravity", id: "c3")]?.state == .needsPermission)
    }

    /// A fixture through the real adapter, as the app would see it.
    func antigravity(_ fixture: String, changes: [String: JSONValue] = [:]) throws -> TetherEvent {
        var envelope = try Fixture.envelope("antigravity", fixture, receivedAt: clock.now)
        if case .object(var fields) = envelope.payload {
            for (key, value) in changes { fields[key] = value }
            envelope.payload = .object(fields)
        }
        return try #require(AntigravityAdapter().normalize(envelope, id: UUID(), now: clock.now))
    }

    // Recorded in M4 (App run, `sleep 15` without a prompt): PreToolUse at 0; at WaitMsBeforeAsync (10 s) the command goes
    // async and the agent calls the model again (PostInvocation +10.06 s, PreInvocation +10.09 s); Stop (fullyIdle false)
    // only at +11.77 s, after the 11 s guess would fire; PostToolUse when the command ends.
    @Test("A slow command that goes async without a prompt never shows a guess (M4 App timeline)")
    func slowCommandNoGuess() throws {
        let store = makeStore()
        let conversation = "00000000-0000-4000-8000-000000000004"
        let key = SessionKey(agent: "antigravity", id: conversation)
        store.apply(try antigravity("PreToolUse-run_command-sleep15"))
        clock.advance(by: 10.09)
        store.apply(try antigravity("PreInvocation", changes: ["conversationId": .string(conversation),
                                                               "invocationNum": .number(1)]))
        clock.advance(by: 0.91)
        store.fireDueApprovalWaits()
        #expect(store.sessions[key]?.state == .working)

        clock.advance(by: 0.77)
        store.apply(try antigravity("Stop-not_fullyIdle"))
        clock.advance(by: 4)
        store.fireDueApprovalWaits()
        #expect(store.sessions[key]?.state == .working)
        #expect(store.sessions[key]?.attentionIsInferred == false)
    }
}
