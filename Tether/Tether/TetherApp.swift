import SwiftUI
import TetherCore

/// Tether's entry point. `LSUIElement` (set in build settings) hides the Dock icon, so the menu bar item
/// is the whole UI in M1.
@main
struct TetherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(state: appDelegate.state)
        } label: {
            StatusIcon(state: appDelegate.state)
        }
    }
}

/// The icon in the menu bar. A separate view so SwiftUI redraws it whenever `state.status` changes.
private struct StatusIcon: View {
    let state: AppState

    var body: some View {
        Image(systemName: state.status.symbolName)
            .accessibilityLabel(state.status.title)
    }
}

/// The menu that opens when you click the icon.
private struct MenuContent: View {
    let state: AppState

    var body: some View {
        Text(state.status.title)
        if let lastEventAt = state.lastEventAt {
            Text("Last update at \(lastEventAt.formatted(date: .omitted, time: .standard))")
        }
        if let problem = state.listenerProblem {
            Text(problem)
        }
        Divider()
        Button("Mark as Seen") { state.markSeen() }
            .disabled(state.status != .done)
        Divider()
        Button("Quit Tether") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}

private extension Status {
    var symbolName: String {
        switch self {
        case .idle: "circle"
        case .working: "circle.dotted"
        case .done: "checkmark.circle.fill"
        }
    }

    var title: String {
        switch self {
        case .idle: "Idle"
        case .working: "Claude is working…"
        case .done: "Claude is done"
        }
    }
}
