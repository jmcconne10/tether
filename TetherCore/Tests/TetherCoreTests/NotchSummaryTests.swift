import Foundation
import Testing
@testable import TetherCore

/// The collapsed notch indicator (M6 plan decisions 2 and 3): how many sessions need you, the most urgent state,
/// whether that's only a guess, and whether anything is working.
@MainActor
@Suite struct NotchSummaryTests {
    let clock = TestClock()

    func makeStore() -> SessionStore {
        let clock = self.clock
        return SessionStore(liveness: FakeLiveness(), now: { clock.now })
    }

    func event(_ kind: TetherEvent.Kind, _ session: String, agent: String = "claude-code",
               attention: TetherEvent.Attention? = nil, tool: TetherEvent.Tool? = nil) -> TetherEvent {
        makeEvent(kind, session: session, agent: agent, at: clock.now, attention: attention, tool: tool)
    }

    @Test("Counts sessions that need you and picks the most urgent state; working and idle don't count")
    func countAndTopState() {
        let store = makeStore()
        store.apply(event(.turnFinished, "a"))
        store.apply(event(.attentionInput, "b", attention: .init(reason: .question)))
        store.apply(event(.turnStarted, "c"))
        store.apply(event(.sessionStarted, "d"))
        let summary = NotchSummary(rows: store.sortedSessions)
        #expect(summary.needsYouCount == 2)
        #expect(summary.topState == .needsInput)
    }

    /// Puts an Antigravity session into the inferred "probably waiting for approval" state (ADR 0003).
    func guess(_ store: SessionStore, _ session: String) {
        let tool = TetherEvent.Tool(name: "run_command", id: "call_\(session)", inferApprovalAfterMs: 11_000)
        store.apply(event(.toolStarted, session, agent: "antigravity", tool: tool))
        clock.advance(by: 12)
        store.fireDueApprovalWaits()
    }

    @Test("A guessed approval wait on top is marked as a guess")
    func guessOnTop() {
        let store = makeStore()
        guess(store, "g")
        store.apply(event(.turnFinished, "a"))
        let summary = NotchSummary(rows: store.sortedSessions)
        #expect(summary.topState == .needsPermission)
        #expect(summary.topIsGuess)
        #expect(summary.needsYouCount == 2)
    }

    @Test("A reported permission request alongside a guess isn't a guess")
    func reportedBeatsGuess() {
        let store = makeStore()
        guess(store, "g")
        store.apply(event(.attentionPermission, "p", attention: .init(reason: .permission),
                          tool: .init(name: "Bash", id: nil)))
        #expect(!NotchSummary(rows: store.sortedSessions).topIsGuess)
    }

    @Test("Working shows the hint; nothing at all is quiet")
    func workingAndQuiet() {
        let store = makeStore()
        #expect(NotchSummary(rows: store.sortedSessions) == NotchSummary(needsYouCount: 0, topState: nil,
                                                                          topIsGuess: false, isWorking: false))
        store.apply(event(.turnStarted, "w"))
        #expect(NotchSummary(rows: store.sortedSessions).isWorking)
    }

    // Wings beside the notch cover menu titles in apps with long menus (seen in Xcode, 2026-12-21), so they show only for
    // a moment when something new needs the user, then shrink to a bar under the notch.

    func summary(_ count: Int, _ top: SessionState?) -> NotchSummary {
        NotchSummary(needsYouCount: count, topState: top, topIsGuess: false, isWorking: false)
    }

    @Test("A first alert, one more alert, or a more urgent one is news")
    func newAlerts() {
        #expect(summary(1, .finished(error: nil)).announcesNewAlert(after: summary(0, nil)))
        #expect(summary(2, .finished(error: nil)).announcesNewAlert(after: summary(1, .finished(error: nil))))
        #expect(summary(1, .needsPermission).announcesNewAlert(after: summary(1, .finished(error: nil))))
    }

    @Test("Nothing new, fewer alerts, a calmer top state, or no alert at all isn't news")
    func notNews() {
        #expect(!summary(1, .finished(error: nil)).announcesNewAlert(after: summary(1, .finished(error: nil))))
        #expect(!summary(1, .finished(error: nil)).announcesNewAlert(after: summary(2, .needsPermission)))
        #expect(!summary(1, .finished(error: nil)).announcesNewAlert(after: summary(1, .needsInput)))
        #expect(!summary(0, nil).announcesNewAlert(after: summary(1, .finished(error: nil))))
    }
}
