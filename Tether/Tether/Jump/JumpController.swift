import AppKit
import Observation
import os
import TetherCore

/// Takes the user to a session: the right terminal tab, pane or editor window if possible, otherwise its app. Where to
/// go is decided by JumpPlanner (TetherCore, unit tested); this carries it out.
@MainActor
@Observable
final class JumpController {
    /// Terminals macOS refused Tether control of, so the menu can say why the tab wasn't selected. The user is asked
    /// per app, so one can be refused while the other works.
    private(set) var deniedTerminals: Set<ScriptableTerminal> = []

    @ObservationIgnored private let store: SessionStore

    private static let log = Logger(subsystem: "io.github.jmcconne10.tether", category: "jump")

    init(store: SessionStore) {
        self.store = store
    }

    /// Marks the session as seen and brings it forward.
    func jump(to key: SessionKey) {
        let session = store.sortedSessions.first { $0.key == key }
        store.markSeen(key)
        guard let session, let plan = JumpPlanner.plan(
            for: session,
            bundleIDOfApp: { Self.userApp(pid: $0)?.bundleIdentifier },
            isRepositoryRoot: { FileManager.default.fileExists(atPath: $0 + "/.git") }),
            let app = Self.userApp(pid: plan.appPID)
        else {
            Self.log.debug("no app to jump to")
            return
        }
        Task { await carryOut(plan, in: app) }
    }

    private func carryOut(_ plan: JumpPlan, in app: NSRunningApplication) async {
        switch plan.refinement {
        case .terminalTab(let terminal, let tty):
            let outcome = await TerminalScripting.select(tty: tty, in: terminal)
            Self.log.debug("terminal tab: \(String(describing: outcome), privacy: .public)")
            switch outcome {
            case .denied: deniedTerminals.insert(terminal)
            case .done: deniedTerminals.remove(terminal)
            case .failed: break
            }
            await activate(app)
            // Again, now that the terminal is in front: activating Terminal prefers a window in the current Space over a
            // selected one that's full screen in its own (seen 2026-12-19). Selecting first as well avoids flashing the
            // wrong window.
            if outcome == .done("found") {
                await waitUntilActive(app)
                _ = await TerminalScripting.select(tty: tty, in: terminal)
            }
            return
        case .projectFolder(let path):
            // A deleted folder would make the editor show an error, so just bring the app forward.
            if FileManager.default.fileExists(atPath: path), await open(folder: path, in: app) { return }
        case nil: break
        }
        await activate(app)
    }

    private func open(folder: String, in app: NSRunningApplication) async -> Bool {
        // Checked at the last moment, because opening would launch an app that has quit.
        guard !app.isTerminated, let url = app.bundleURL else { return false }
        do {
            _ = try await NSWorkspace.shared.open([URL(filePath: folder, directoryHint: .isDirectory)],
                                                  withApplicationAt: url, configuration: .init())
            Self.log.debug("opened the project folder")
            return true
        } catch {
            Self.log.debug("folder not opened: \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    /// Through NSWorkspace, not `NSRunningApplication.activate()`: macOS may refuse that from an app that isn't active
    /// itself, and the notch panel never is. It also brings back a window if all are minimized, like a Dock click.
    private func activate(_ app: NSRunningApplication) async {
        guard !app.isTerminated, let url = app.bundleURL else {
            Self.log.debug("app not activated: it has quit")
            return
        }
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            Self.log.debug("activated the app")
        } catch {
            Self.log.debug("app not activated: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// macOS reports the app as opened slightly before it's actually in front. Gives up after a second.
    private func waitUntilActive(_ app: NSRunningApplication) async {
        for _ in 0..<20 {
            guard !app.isTerminated, !app.isActive else { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The running app with this PID, if it's one with a Dock icon (not a helper or background agent).
    ///
    /// Look it up once per jump and keep it: a second lookup by PID, after selecting the tab, often returned nil for an app
    /// that was still running, so it never came forward (iTerm2, seen 2026-12-28). The list of running apps is a fallback
    /// in case the first lookup does that too.
    private static func userApp(pid: Int32) -> NSRunningApplication? {
        let found = NSRunningApplication(processIdentifier: pid)
            ?? NSWorkspace.shared.runningApplications.first { $0.processIdentifier == pid }
        guard let app = found, !app.isTerminated,
              app.activationPolicy == .regular else { return nil }
        return app
    }

    // MARK: Permission

    /// Notices when the user allows it in System Settings, which macOS doesn't report. Only checks while the note shows.
    func refreshPermission() async {
        for terminal in deniedTerminals where await TerminalScripting.permission(for: terminal) == noErr {
            deniedTerminals.remove(terminal)
        }
    }

    func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        else { return }
        NSWorkspace.shared.open(url)
    }
}
