import AppKit
import SwiftUI
import TetherCore

/// The notice shown after Tether installs hooks automatically (CLAUDE.md decision 6, §9 decision 2): exactly
/// what changed in which file, with Undo. An AppKit window, because an agent app (no Dock icon) has no
/// SwiftUI window scene to open from launch code.
@MainActor
final class InstallNoticeController {
    private var window: NSWindow?

    func show(_ change: ClaudeInstaller.Change, hooks: ClaudeHooks) {
        let view = InstallNoticeView(change: change, hooks: hooks) { [weak self] in self?.close() }
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Tether"
        window.contentView = NSHostingView(rootView: view)
        window.isReleasedWhenClosed = false
        // An agent app launched in the background can't make itself active (macOS treats activate() as a
        // request and may refuse it), so the window would open behind the user's current app. Float it and
        // bring it forward regardless; the notice must be seen (CLAUDE.md decision 6). Found in M3 testing.
        window.level = .floating
        window.center()
        self.window = window
        NSApp.activate()
        window.orderFrontRegardless()
        window.makeKey()
    }

    private func close() {
        window?.close()
        window = nil
    }
}

private struct InstallNoticeView: View {
    let change: ClaudeInstaller.Change
    let hooks: ClaudeHooks
    let close: () -> Void
    @State private var undoing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tether connected to Claude Code").font(.headline)
            Text("So Tether can tell when Claude needs you, it added a hook for these events to **\((change.path as NSString).abbreviatingWithTildeInPath)**:")
                .fixedSize(horizontal: false, vertical: true)
            Text(change.events.joined(separator: ", "))
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text("Your other settings and hooks weren't changed. The original file is backed up in ~/Library/Application Support/Tether/backups. You can uninstall from the menu at any time.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
