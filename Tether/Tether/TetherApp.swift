import SwiftUI
import TetherCore

/// Tether's entry point. `LSUIElement` (set in build settings) hides the Dock icon, so the menu bar item
/// is the whole UI until the notch arrives in M6.
@main
struct TetherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(appDelegate: appDelegate)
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
    let appDelegate: AppDelegate
    private var store: SessionStore { appDelegate.store }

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
                Text("\(session.projectName) — \(session.title) · \(session.agentLabel) · \(Self.age(since: session.stateChangedAt))")
            }
        }
        if let problem = store.listenerProblem {
            Divider()
            Text(problem)
        }
        Divider()
        AgentHooksSection(hooks: appDelegate.claudeHooks)
        AgentHooksSection(hooks: appDelegate.antigravityHooks)
        NotchDisplayMenu(notch: appDelegate.notch)
        Toggle("Guess When Antigravity Is Waiting for Approval", isOn: Binding(
            get: { store.inferApprovalWaits },
            set: { appDelegate.setInferApprovalWaits($0) }))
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

/// Which display the notch overlay uses: Automatic (the built-in display, or the one with the menu bar when the lid
/// is closed) or a display the user picked, remembered across launches.
private struct NotchDisplayMenu: View {
    let notch: NotchController

    var body: some View {
        Picker("Notch Display", selection: Binding(get: { notch.preference }, set: { notch.setPreference($0) })) {
            Text("Automatic").tag(DisplayPreference.automatic)
            ForEach(notch.displays, id: \.id) { display in
                Text(display.name).tag(DisplayPreference.display(id: display.id, name: display.name))
            }
        }
    }
}

/// Whether Tether's hooks for one agent are installed, with Install or Uninstall.
private struct AgentHooksSection: View {
    let hooks: AgentHooks

    var body: some View {
        switch hooks.status {
        case .checking:
            Text("\(hooks.displayName) hooks: checking…")
        case .installed:
            Text("\(hooks.displayName) hooks: installed")
            Button("Uninstall \(hooks.displayName) Hooks") { Task { _ = await hooks.uninstall() } }
        case .notInstalled:
            Text("\(hooks.displayName) hooks: not installed")
            Button("Install \(hooks.displayName) Hooks") { Task { await hooks.install() } }
        case .notDetected:
            Text("\(hooks.displayName) not found")
        case .problem(let message):
            Text("\(hooks.displayName) hooks: \(message)")
            Button("Try Installing Again") { Task { await hooks.install() } }
        }
    }
}

private extension Session {
    /// The state in words; an inferred alert says it's a guess (ADR 0003).
    var title: String {
        state == .needsPermission && attentionIsInferred ? "Probably waiting for approval" : state.title
    }

    /// Which agent, and which product where known (Antigravity App, IDE or CLI; M6 shows this better).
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
