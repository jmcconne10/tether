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
            StatusIcon(state: appDelegate.store.mostUrgentState,
                       count: NotchSummary(rows: appDelegate.store.sortedSessions).needsYouCount)
        }
    }
}

/// The menu bar icon: the state of the session that most needs you, and how many need you when more than one does
/// (one state alone could hide another agent's alert, noticed in M5).
private struct StatusIcon: View {
    let state: SessionState?
    let count: Int

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: state?.symbolName ?? "circle")
            if count > 1 { Text("\(count)") }
        }
        .accessibilityLabel(count > 1 ? "\(count) sessions need you" : state?.title ?? "No sessions")
    }
}

/// The menu: one row per session, most urgent first. Clicking a row jumps to it and marks it as seen.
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
                appDelegate.jumper.jump(to: session.key)
            } label: {
                Image(systemName: session.state.symbolName)
                Text("\(session.projectName) — \(session.title) · \(session.agentLabel) · \(session.age(at: .now))")
            }
        }
        if let problem = store.listenerProblem {
            Divider()
            Text(problem)
        }
        Divider()
        if appDelegate.mustMove {
            Text("Tether is running from the disk image")
            Button("Move to Applications…") { appDelegate.offerMove() }
        } else {
            AgentHooksSection(hooks: appDelegate.claudeHooks)
            AgentHooksSection(hooks: appDelegate.antigravityHooks)
        }
        AlertsMenu(alerts: appDelegate.alerts)
        // Here, not inside the submenu: the owner turned notifications on, macOS refused, and the note went unseen.
        if appDelegate.alerts.notificationsBlocked {
            Text("macOS is blocking Tether's notifications")
            Button("Open Notification Settings…") { appDelegate.alerts.openSystemSettings() }
        }
        if !appDelegate.jumper.deniedTerminals.isEmpty {
            if appDelegate.jumper.deniedTerminals.contains(.terminal) {
                Text("macOS won't let Tether select Terminal tabs")
            }
            if appDelegate.jumper.deniedTerminals.contains(.iTerm2) {
                Text("macOS won't let Tether select iTerm2 panes")
            }
            Button("Open Automation Settings…") { appDelegate.jumper.openSystemSettings() }
        }
        Toggle("Show in Notch", isOn: Binding(get: { appDelegate.notch.isEnabled },
                                              set: { appDelegate.notch.setEnabled($0) }))
        Toggle("Approve from Notch", isOn: Binding(get: { appDelegate.settings.approveFromNotch },
                                                   set: { appDelegate.setApproveFromNotch($0) }))
            .disabled(!appDelegate.notch.isEnabled)
        NotchDisplayMenu(notch: appDelegate.notch)
        Toggle("Show on Desk Keypad", isOn: Binding(get: { appDelegate.keypad.isEnabled },
                                                    set: { appDelegate.keypad.setEnabled($0) }))
        if appDelegate.keypad.isEnabled {
            Text("Keypad: \(appDelegate.keypad.statusTitle)")
            if appDelegate.keypad.wifiIsBlocked {
                Text("macOS may be blocking Tether's local network access")
                Button("Open Local Network Settings…") { appDelegate.keypad.openLocalNetworkSettings() }
            }
            Button("Desk Keypad Wi-Fi…") { appDelegate.keypadWifiWindow.show() }
        }
        Toggle("Guess When Antigravity Is Waiting for Approval", isOn: Binding(
            get: { store.inferApprovalWaits },
            set: { appDelegate.setInferApprovalWaits($0) }))
        Toggle("Open at Login", isOn: Binding(get: { appDelegate.loginItem.isEnabled },
                                              set: { appDelegate.loginItem.setEnabled($0) }))
        if appDelegate.updater.isAvailable {
            Toggle("Check for Updates Automatically", isOn: Binding(
                get: { appDelegate.updater.automaticallyChecks },
                set: { appDelegate.updater.automaticallyChecks = $0 }))
            Button("Check for Updates…") { appDelegate.updater.checkForUpdates() }
                .disabled(!appDelegate.updater.canCheckForUpdates)
        }
        Divider()
        Button("Mark All as Seen") { store.markAllSeen() }
            .disabled(!sessions.contains { $0.state.isFinished })
        Button("Quit Tether") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// Sounds, notifications and which agents may use them (M7 plan decision 10).
private struct AlertsMenu: View {
    let alerts: AlertController

    var body: some View {
        Menu("Alerts") {
            Toggle("Play Sounds", isOn: Binding(get: { alerts.settings.playSounds },
                                                set: { alerts.setPlaySounds($0) }))
            Toggle("Show Notifications", isOn: Binding(get: { alerts.settings.showNotifications },
                                                       set: { alerts.setShowNotifications($0) }))
            Divider()
            agentToggle("Claude Code", agent: "claude-code")
            agentToggle("Antigravity", agent: "antigravity")
        }
    }

    private func agentToggle(_ name: String, agent: String) -> some View {
        Toggle(name, isOn: Binding(get: { !alerts.settings.mutedAgents.contains(agent) },
                                   set: { alerts.setAlerts($0, forAgent: agent) }))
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
        // With the overlay off, picking a display would do nothing visible and look broken (owner's check, 2026-12-19).
        .disabled(!notch.isEnabled)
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
