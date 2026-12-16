import AppKit
import TetherCore

/// Hooks into the app's launch and quit, which SwiftUI's `App` doesn't expose directly.
/// Connected in `TetherApp` with `@NSApplicationDelegateAdaptor`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var listener: SocketListener?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let state = self.state
        let listener = SocketListener(path: SupportPaths.socketPath()) { message in
            // Called on the listener's background queue. AppState lives on the main actor, so hop there.
            Task { @MainActor in state.apply(message) }
        }
        do {
            try listener.start()
            self.listener = listener
        } catch {
            state.reportListenerFailure(error)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Remove the socket so hooks fail at once instead of connecting to nothing.
        listener?.stop()
    }
}
