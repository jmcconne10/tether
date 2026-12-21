import AppKit
import SwiftUI
import TetherCore

/// The notice shown after Tether installs hooks automatically (CLAUDE.md decision 6, §9 decision 2): exactly
/// what changed in which file, with Undo. An AppKit window, because an agent app (no Dock icon) has no
/// SwiftUI window scene to open from launch code.
@MainActor
final class InstallNoticeController {
    /// One window per agent: on a first launch both Claude Code and Antigravity may be installed at once.
    private var windows: [String: NSWindow] = [:]

    func show(_ change: HookInstaller.Change, hooks: AgentHooks, loginItem: LoginItem) {
        let name = hooks.displayName
        let view = InstallNoticeView(change: change, hooks: hooks, loginItem: loginItem) { [weak self] in self?.close(name) }
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Tether"
        window.contentView = NSHostingView(rootView: view)
        window.isReleasedWhenClosed = false
        // An agent app launched in the background can't make itself active (macOS treats activate() as a
        // request and may refuse it), so the window would open behind the user's current app. Float it and
        // bring it forward regardless; the notice must be seen (CLAUDE.md decision 6). Found in M3 testing.
        window.level = .floating
        window.center()
        // Offset a second notice so it doesn't hide the first.
        if !windows.isEmpty { window.setFrameOrigin(window.frame.origin.applying(.init(translationX: 30, y: -30))) }
        windows[name]?.close()
        windows[name] = window
        NSApp.activate()
        window.orderFrontRegardless()
        window.makeKey()
    }

    private func close(_ name: String) {
        windows[name]?.close()
        windows[name] = nil
    }
}

private struct InstallNoticeView: View {
    let change: HookInstaller.Change
    let hooks: AgentHooks
    let loginItem: LoginItem
    let close: () -> Void
    @State private var undoing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tether connected to \(hooks.displayName)").font(.headline)
            Text("So Tether can tell when \(hooks.displayName) needs you, it added a hook for these events to **\((change.path as NSString).abbreviatingWithTildeInPath)**:")
                .fixedSize(horizontal: false, vertical: true)
            Text(change.events.joined(separator: ", "))
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text(change.createdFile
                 ? "The file didn't exist before, so Tether created it. Undo deletes it again. You can uninstall from the menu at any time."
                 : "Your other settings and hooks weren't changed. The original file is backed up in ~/Library/Application Support/Tether/backups. You can uninstall from the menu at any time.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            // M10 plan, key decision 11: on by default, and the first-launch notice is where the user sees that.
            Toggle("Open Tether at login", isOn: Binding(get: { loginItem.isEnabled }, set: { loginItem.setEnabled($0) }))
                        if case .problem(let message) = hooks.status {
                Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Undo") {
                    undoing = true
                    Task {
                        if await hooks.uninstall() { close() }
                        undoing = false
                    }
                }
                .disabled(undoing)
                Button("OK", action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
