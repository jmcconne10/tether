import Foundation
import Testing
@testable import TetherCore

// Expected states come from the state table in docs/protocol.md §3.
@Suite struct SessionTests {
    /// A session already in `state`, so each row can start from a chosen state.
    func session(in state: SessionState) -> Session {
        var session = Session(first: makeEvent(.sessionStarted))
        session.state = state
        return session
    }

    @Test("Each event kind moves the session to the state in the table", arguments: [
        (SessionState.working, TetherEvent.Kind.sessionStarted, SessionState.idle),
        (.idle, .turnStarted, .working),
        (.finished(error: nil), .turnStarted, .working),
        (.needsPermission, .toolStarted, .working),
        (.needsPermission, .toolFinished, .working),
        (.working, .attentionPermission, .needsPermission),
        (.working, .attentionInput, .needsInput),
        (.working, .turnFinished, .finished(error: nil)),
        (.working, .turnInterrupted, .idle),
        (.needsPermission, .turnInterrupted, .idle),
    ])
    func transition(from: SessionState, kind: TetherEvent.Kind, expected: SessionState) {
        #expect(session(in: from).applying(makeEvent(kind)).state == expected)
    }

    @Test("A session first seen mid-turn starts from that event's state, not idle")
    func firstEventSetsState() {
        #expect(Session(first: makeEvent(.toolStarted)).state == .working)
    }

    // docs/protocol.md §3: idle_prompt means "waiting for your next prompt", which finished/idle already say.
    @Test("An idle input request doesn't re-alert a finished or idle session", arguments: [
        (SessionState.finished(error: nil), SessionState.finished(error: nil)),
        (.idle, .idle),
        (.working, .needsInput),
    ])
    func idleInputException(from: SessionState, expected: SessionState) {
        let event = makeEvent(.attentionInput, attention: .init(reason: .idle, confidence: .reported))

        #expect(session(in: from).applying(event).state == expected)
    }

    @Test("A failed turn finishes with the error details, else the error type", arguments: [
        (TetherEvent.Outcome(reason: "rate_limit", error: "429 Too Many Requests"), "429 Too Many Requests"),
        (TetherEvent.Outcome(reason: "rate_limit"), "rate_limit"),
        (nil, "Failed"),
    ])
    func failedTurn(outcome: TetherEvent.Outcome?, expectedError: String) {
        let next = session(in: .working).applying(makeEvent(.turnFailed, outcome: outcome))

        #expect(next.state == .finished(error: expectedError))
    }

    @Test("A turn that ends with background work still running stays working (no alert)")
    func finishedWithBackgroundWork() {
        let event = makeEvent(.turnFinished, outcome: .init(backgroundWork: true))

        #expect(session(in: .working).applying(event).state == .working)
    }

    @Test("Keeps folder, project name and agent PID, and tracks when the state last changed")
    func tracksDetailsAndTimes() {
        let t1 = Date(timeIntervalSince1970: 1_000), t2 = t1 + 5, t3 = t1 + 9

        var session = Session(first: makeEvent(.turnStarted, at: t1, cwd: "/Users/dev/projects/demo", agentPID: 100))
        #expect(session.cwd == "/Users/dev/projects/demo")
        #expect(session.projectName == "demo")
        #expect(session.agentPID == 100)
        #expect(session.lastEventAt == t1)
        #expect(session.stateChangedAt == t1)

        // Same state, and no cwd or PID on this event: details kept, only lastEventAt moves.
        session = session.applying(makeEvent(.toolStarted, at: t2, cwd: nil, agentPID: nil))
        #expect(session.cwd == "/Users/dev/projects/demo")
        #expect(session.agentPID == 100)
        #expect(session.lastEventAt == t2)
        #expect(session.stateChangedAt == t1)

        session = session.applying(makeEvent(.turnFinished, at: t3))
        #expect(session.stateChangedAt == t3)
    }

    @Test("Marking as seen clears finished (with or without error) and leaves other states alone", arguments: [
        (SessionState.finished(error: nil), SessionState.idle),
        (.finished(error: "rate_limit"), .idle),
        (.working, .working),
        (.needsPermission, .needsPermission),
        (.needsInput, .needsInput),
    ])
    func markSeen(from: SessionState, expected: SessionState) {
        #expect(session(in: from).markedSeen(at: Date(timeIntervalSince1970: 2_000)).state == expected)
    }

    @Test("The recorded AskUserQuestion sequence ends in needs input, not needs permission")
    func askUserQuestionSequence() throws {
        let adapter = ClaudeCodeAdapter()
        let events = try ["UserPromptSubmit", "PreToolUse-AskUserQuestion", "PermissionRequest-AskUserQuestion",
                          "Notification-permission_prompt-for-question"].map { name in
            try #require(adapter.normalize(try Fixture.envelope("claude-code", name), id: UUID(), now: .now))
        }

        var session = Session(first: events[0])
        for event in events.dropFirst() { session = session.applying(event) }

        #expect(session.state == .needsInput)
    }

    @Test("A permission request that names a tool still wins over waiting for input")
    func toolPermissionOverridesInput() {
        var event = makeEvent(.attentionPermission, attention: .init(reason: .permission, confidence: .reported))
        event.tool = .init(name: "Bash")

        #expect(session(in: .needsInput).applying(event).state == .needsPermission)
    }
}

@Suite struct SessionProductTests {
    @Test("A session keeps the product it was first seen with when later events don't name one")
    func keepsProduct() {
        var first = makeEvent(.turnStarted, agent: "antigravity")
        first.product = "antigravity-ide"
        let session = Session(first: first).applying(makeEvent(.turnFinished, agent: "antigravity"))
        #expect(session.product == "antigravity-ide")
    }
}
