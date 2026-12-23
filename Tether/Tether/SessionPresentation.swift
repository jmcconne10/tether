import SwiftUI
import TetherCore

// Words, symbols and colors for sessions, shared by the menu and the notch so they always say the same thing.

extension Session {
    /// The state in words; an inferred alert says it's a guess (ADR 0003).
    var title: String {
        state == .needsPermission && attentionIsInferred ? "Probably waiting for approval" : state.title
    }

    /// Which agent, and which product where known (Antigravity App, IDE or CLI).
    var agentLabel: String {
        switch product ?? key.agent {
        case "claude-code": "Claude Code"
        case "antigravity-app": "Antigravity App"
        case "antigravity-ide": "Antigravity IDE"
        case "antigravity-cli": "Antigravity CLI"
        case "antigravity": "Antigravity"
        case let other: other
        }
    }
}

extension SessionState {
    var symbolName: String {
        switch self {
        case .idle: "circle"
        case .working: "circle.dotted"
        case .needsPermission: "hand.raised.circle.fill"
        case .needsInput: "questionmark.circle.fill"
        case .finished(error: nil): "checkmark.circle.fill"
        case .finished: "xmark.circle.fill"
        }
    }

    var title: String {
        switch self {
        case .idle: "Idle"
        case .working: "Working…"
        case .needsPermission: "Needs permission"
        case .needsInput: "Needs input"
        case .finished(error: nil): "Finished"
        case .finished(let error?): "Failed: \(error)"
        }
    }

    /// The state's color in the notch: one hue per kind of attention, so the collapsed indicator reads at a glance.
    var color: Color {
        switch self {
        // Not `.secondary`: that follows the system appearance, so in light mode it's dark on the notch's black.
        case .idle, .working: .white.opacity(0.6)
        case .needsPermission: .orange
        case .needsInput: .blue
        case .finished(error: nil): .green
        case .finished: .red
        }
    }
}

extension Session {
    /// "now", "3m", "2h": short enough for a menu or notch row.
    func age(at now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(stateChangedAt)))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(seconds / 60)m"
        default: return "\(seconds / 3600)h"
        }
    }
}
