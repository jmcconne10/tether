import AppKit
import TetherCore

/// Hooks into the app's launch and quit, which SwiftUI's `App` doesn't expose directly.
/// Connected in `TetherApp` with `@NSApplicationDelegateAdaptor`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = SessionStore(liveness: KillProcessLiveness())
    private var listener: SocketListener?
    private var sweepTask: Task<Void, Never>?

    /// How often dead and idle sessions are cleaned up (docs/protocol.md §3, Cleanup).
    private static let sweepInterval: Duration = .seconds(15)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = self.store
        let pipeline = HookPipeline(adapters: [ClaudeCodeAdapter()])
        let listener = SocketListener(path: SupportPaths.socketPath()) { data in
            // Runs on the listener's background queue, so decoding stays off the main thread.
            guard let event = pipeline.handle(data) else { return }
            // DispatchQueue.main keeps events in arrival order (unstructured Tasks don't promise that).
            DispatchQueue.main.async {
                MainActor.assumeIsolated { store.apply(event) }
            }
        }
        do {
            try listener.start()
            self.listener = listener
        } catch {
            store.reportListenerFailure(error)
        }

        sweepTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.sweepInterval)
                store.sweep()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        sweepTask?.cancel()
        // Remove the socket so hooks fail at once instead of connecting to nothing.
        listener?.stop()
    }
}
