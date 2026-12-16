import Foundation
import Testing
@testable import TetherCore

/// Builds a minimal hook payload. Only `hook_event_name` matters to AppState.
private func hook(_ eventName: String) throws -> HookMessage {
    try HookMessage(json: Data(#"{"session_id": "abc123", "hook_event_name": "\#(eventName)"}"#.utf8))
}

// AppState is @MainActor, so the tests that touch it run on the main actor too.
@MainActor
@Suite struct AppStateTests {
    @Test("UserPromptSubmit sets the status to working")
    func promptSubmitMeansWorking() throws {
        let state = AppState()

        state.apply(try hook("UserPromptSubmit"))

        #expect(state.status == .working)
    }

    @Test("Stop sets the status to done")
    func stopMeansDone() throws {
        let state = AppState()
        state.apply(try hook("UserPromptSubmit"))

        state.apply(try hook("Stop"))

        #expect(state.status == .done)
    }

    @Test("Events Tether doesn't know leave the status unchanged", arguments: ["PreToolUse", "Notification", "SessionEnd", "SomethingNew"])
    func unknownEventsAreIgnored(eventName: String) throws {
        let state = AppState()
        state.apply(try hook("UserPromptSubmit"))

        state.apply(try hook(eventName))

        #expect(state.status == .working)
    }

    @Test("Mark as seen turns done back into idle")
    func markSeenClearsDone() throws {
        let state = AppState()
        state.apply(try hook("UserPromptSubmit"))
        state.apply(try hook("Stop"))

        state.markSeen()

        #expect(state.status == .idle)
    }

    @Test("Mark as seen while Claude is working leaves it working")
    func markSeenKeepsWorking() throws {
        let state = AppState()
        state.apply(try hook("UserPromptSubmit"))

        state.markSeen()

        #expect(state.status == .working)
    }

    @Test("A recognized event records when it arrived")
    func recognizedEventRecordsTime() throws {
        let state = AppState()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        state.apply(try hook("UserPromptSubmit"), at: t0)

        #expect(state.lastEventAt == t0)
    }

    @Test("An unknown event does not update the last event time")
    func unknownEventKeepsTime() throws {
        let state = AppState()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        state.apply(try hook("UserPromptSubmit"), at: t0)

        state.apply(try hook("PreToolUse"), at: t0.addingTimeInterval(60))

        #expect(state.lastEventAt == t0)
    }

    @Test("A listener failure is reported in words; another running copy gets its own message")
    func listenerFailureIsDescribed() {
        let alreadyRunning = AppState()
        alreadyRunning.reportListenerFailure(SocketListener.StartError.alreadyRunning)
        #expect(alreadyRunning.listenerProblem == "Another copy of Tether is already running.")

        let other = AppState()
        other.reportListenerFailure(SocketListener.StartError.system(call: "bind", errno: EACCES))
        #expect(other.listenerProblem == "Can't listen for hooks (bind failed: Permission denied).")
    }
}
