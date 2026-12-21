import AppKit
import os
import TetherCore

/// Carries out `LaunchGate`'s decisions that need AppKit: "already running" and "move to Applications" (M10 plan, key
/// decisions 10 and 12). Both use a plain `NSAlert`, raised to `.floating` so it isn't hidden behind other apps' windows
/// (CLAUDE.md decision 7).
@MainActor
enum LaunchLocation {
    nonisolated private static let log = Logger(subsystem: "io.github.jmcconne10.tether", category: "launch")

    static func volumeIsReadOnly(_ bundle: URL = Bundle.main.bundleURL) -> Bool {
        (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
    }

    static func quitAlreadyRunning() {
        let alert = NSAlert()
        alert.messageText = "Tether is already running"
        alert.informativeText = "Look for its icon in the menu bar. This copy will quit without changing anything."
        run(alert)
        NSApp.terminate(nil)
    }

    /// Offers the move. Returns only if the user chose to keep running from here (hooks stay untouched).
    /// - Parameter beforeRelaunch: called just before the new copy opens, to free the socket for it.
    static func offerMove(beforeRelaunch: () -> Void) {
        let alert = NSAlert()
        alert.messageText = "Move Tether to Applications?"
        alert.informativeText = """
            Tether is running from the disk image. It needs to live in Applications so Claude Code and Antigravity \
            can keep reaching it after the disk image is ejected. Until it's moved, Tether won't connect to them.
            """
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        guard run(alert) == .alertFirstButtonReturn else { return }

        let source = Bundle.main.bundleURL
        let destination = URL(filePath: "/Applications/Tether.app")
        do {
            let files = FileManager.default
            if files.fileExists(atPath: destination.path) {
                // An older copy: to the Trash, not deleted, so the user can get it back.
                try files.trashItem(at: destination, resultingItemURL: nil)
            }
            try files.copyItem(at: source, to: destination)
            // This copy already passed Gatekeeper's check to be running at all. Without the quarantine flag the new copy
            // isn't translocated again on launch, which would put us right back here.
            removeQuarantine(destination)
        } catch {
            log.error("move to Applications failed: \(error.localizedDescription, privacy: .public)")
            let failed = NSAlert()
            failed.messageText = "Tether couldn't move itself"
            failed.informativeText = "Drag Tether from the disk image into your Applications folder, then open it from there."
            run(failed)
            return
        }

        beforeRelaunch()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: configuration) { _, error in
            if let error { log.error("relaunch failed: \(error.localizedDescription, privacy: .public)") }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    private static func removeQuarantine(_ url: URL) {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { return }
        removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        for case let item as URL in enumerator {
            removexattr(item.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        }
    }

    @discardableResult
    private static func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApp.activate()
        alert.window.level = .floating
        return alert.runModal()
    }
}
