import SwiftUI
import TetherCore

/// Tether's entry point. `LSUIElement` (set in build settings) hides the Dock icon, so the menu bar item
/// is the whole UI until the notch arrives in M6.
@main
struct TetherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(store: appDelegate.store, claudeHooks: appDelegate.claudeHooks)
        } label: {
            StatusIcon(state: appDelegate.store.mostUrgentState)
        }
    }
}

/// The menu bar icon: the state of the session that most needs you.
private struct StatusIcon: View {
    let state: SessionState?

    var body: some View {
        Image(systemName: state?.symbolName ?? "circle")
            .accessibilityLabel(state?.title ?? "No sessions")
    }
}

/// The menu: one row per session, most urgent first. Clicking a row marks it as seen.
private struct MenuContent: View {
    let store: SessionStore
    let claudeHooks: ClaudeHooks

    var body: some View {
        let sessions = store.sortedSessions
        if sessions.isEmpty {
            Text("No active sessions")
        }
        ForEach(sessions, id: \.key) { session in
            Button {
                store.markSeen(session.key)
            } label: {
                Image(systemName: session.state.symbolName)
                Text("\(session.projectName) — \(session.state.title) · \(Self.age(since: session.stateChangedAt))")
            }
        }
        if let problem = store.listenerProblem {
            Divider()
            Text(problem)
        }
        Divider()
        ClaudeHooksSection(hooks: claudeHooks)
        Divider()
        Button("Mark All as Seen") { store.markAllSeen() }
            .disabled(!sessions.contains { $0.state.isFinished })
        Button("Quit Tether") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// "now", "3m", "2h": short enough for a menu row. Recomputed each time the menu redraws.
    private static func age(since date: Date) -> String {
        let seconds = max(0, Int(Date.now.timeIntervalSince(date)))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(seconds / 60)m"
        default: return "\(seconds / 3600)h"
        }
    }
}

/// Whether Tether's Claude Code hooks are installed, with Install or Uninstall.
private struct ClaudeHooksSection: View {
    let hooks: ClaudeHooks

    var body: some View {
        switch hooks.status {
        case .checking:
            Text("Claude Code hooks: checking…")
        case .installed:
            Text("Claude Code hooks: installed")
            Button("Uninstall Claude Code Hooks") { Task { _ = await hooks.uninstall() } }
        case .notInstalled:
            Text("Claude Code hooks: not installed")
            Button("Install Claude Code Hooks") { Task { await hooks.install() } }
        case .notDetected:
            Text("Claude Code not found")
        case .problem(let message):
            Text("Claude Code hooks: \(message)")
            Button("Try Installing Again") { Task { await hooks.install() } }
        }
    }
}

private extension SessionState {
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
}
