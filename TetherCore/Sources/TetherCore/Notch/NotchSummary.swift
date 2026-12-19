import Foundation

/// What the collapsed notch indicator shows, from the session rows (plan decisions 2 and 3).
public struct NotchSummary: Sendable, Equatable {
    /// Rows that need the user: waiting for permission or input, or finished and not yet seen.
    public var needsYouCount: Int
    /// The most urgent of those states, or nil when nothing needs the user.
    public var topState: SessionState?
    /// True when every row in `topState` is a guess (Antigravity's inferred approval wait), so the UI can look less sure.
    public var topIsGuess: Bool
    /// Something is working (the small hint beside the notch, decided 2026-12-18).
    public var isWorking: Bool

    public init(needsYouCount: Int, topState: SessionState?, topIsGuess: Bool, isWorking: Bool) {
        self.needsYouCount = needsYouCount
        self.topState = topState
        self.topIsGuess = topIsGuess
        self.isWorking = isWorking
    }

    public init(rows: [Session]) {
        let needsYou = rows.filter { $0.state.urgency >= SessionState.finished(error: nil).urgency }
        needsYouCount = needsYou.count
        topState = needsYou.max { $0.state.urgency < $1.state.urgency }?.state
        let top = topState
        // One reported alert at the top level is enough to show it as certain.
        topIsGuess = top != nil && needsYou.filter { $0.state == top }.allSatisfy(\.attentionIsInferred)
        isWorking = rows.contains { $0.state == .working }
    }
}
