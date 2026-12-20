import AppKit
import os
import TetherCore

/// Hooks into the app's launch and quit, which SwiftUI's `App` doesn't expose directly.
/// Connected in `TetherApp` with `@NSApplicationDelegateAdaptor`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = SessionStore(liveness: KillProcessLiveness(), cleanupPolicies: ["antigravity": .antigravity])
    let claudeHooks = AgentHooks(displayName: "Claude Code")
    let antigravityHooks = AgentHooks(displayName: "Antigravity")
    private let notice = InstallNoticeController()
    private(set) lazy var jumper = JumpController(store: store)
    private let pipeline = HookPipeline(adapters: [ClaudeCodeAdapter(), AntigravityAdapter()])
    private(set) lazy var replies = PermissionReplies(store: store) { [pipeline] in pipeline.reply($0, to: $1) }
    private(set) lazy var notch = NotchController(store: store, jumper: jumper, replies: replies)
    let settings = PermissionSettings()
    private(set) lazy var alerts = AlertController(store: store, jumper: jumper)
    private var listener: SocketListener?
    private var sweepTask: Task<Void, Never>?
    /// Sleeps until the next possible "probably waiting for approval" guess (ADR 0003), rescheduled after each event.
    private var approvalTask: Task<Void, Never>?

    private static let log = Logger(subsystem: "io.github.jmcconne10.tether", category: "approval-guess")

    /// How often dead and idle sessions are cleaned up (docs/protocol.md §3, Cleanup).
    private static let sweepInterval: Duration = .seconds(15)

    /// UserDefaults key for the "guess when Antigravity is waiting for approval" setting (on by default).
    static let inferApprovalWaitsKey = "inferApprovalWaits"

    func applicationWillFinishLaunching(_ notification: Notification) {
        alerts.start()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [Self.inferApprovalWaitsKey: true])
        store.inferApprovalWaits = UserDefaults.standard.bool(forKey: Self.inferApprovalWaitsKey)

        let store = self.store
        let pipeline = self.pipeline
        let listener = SocketListener(path: SupportPaths.socketPath(), onMessage: { [weak self] data, connection in
            // Runs on the listener's background queue, so decoding stays off the main thread.
            guard let event = pipeline.handle(data) else { return }
            // DispatchQueue.main keeps events in arrival order (unstructured Tasks don't promise that).
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // Dropping the connection lets the hook go, so Claude's own prompt is the only one.
                    let canAnswer = self.settings.approveFromNotch && self.notch.isShowing
                    self.alerts.deliver(self.replies.apply(event, connection: canAnswer ? connection : nil))
                    self.scheduleApprovalCheck()
                }
            }
        })
        do {
            try listener.start()
            self.listener = listener
        } catch {
            store.reportListenerFailure(error)
        }

        // The helper ships inside the app. Hooks point at wherever this copy of the app is, and a later launch
        // from a new location repairs them (HookInstaller.launch).
        let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/tether-hook").path
        let supportDir = SupportPaths.supportFolder()
        if FileManager.default.isExecutableFile(atPath: helper) {
            for hooks in [claudeHooks, antigravityHooks] {
                hooks.onAutoInstall = { [notice] change, hooks in notice.show(change, hooks: hooks) }
            }
            claudeHooks.start {
                let discovery = await ClaudeEnvironment.discover()
                return ClaudeInstaller(configDir: discovery.configDir, supportDir: supportDir, helperPath: helper,
                                       version: discovery.version).installer
            }
            antigravityHooks.start {
                let gemini = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".gemini").path
                return HookInstaller(format: AntigravityHookFormat(geminiDir: gemini, helperPath: helper),
                                     supportDir: supportDir)
            }
        } else {
            claudeHooks.reportMissingHelper()
            antigravityHooks.reportMissingHelper()
        }

        notch.start()

        sweepTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.sweepInterval)
                store.sweep()
                self?.replies.sweep()
                await self?.alerts.refreshPermission()
                await self?.jumper.refreshPermission()
            }
        }
    }

    /// Turning it off also lets go of every hook that's waiting.
    func setApproveFromNotch(_ on: Bool) {
        settings.approveFromNotch = on
        if !on { replies.releaseAll() }
    }

    /// Changes the inference setting and remembers it. Turning it off also takes back a guess that's showing.
    func setInferApprovalWaits(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.inferApprovalWaitsKey)
        store.inferApprovalWaits = on
        scheduleApprovalCheck()
    }

    /// Wakes up at the store's next approval deadline to turn silence into a guess. Every event can add or cancel a
    /// deadline, so this is rescheduled after each one.
    private func scheduleApprovalCheck() {
        approvalTask?.cancel()
        approvalTask = nil
        guard let deadline = store.nextApprovalDeadline else { return }
        Self.log.debug("approval check in \(deadline.timeIntervalSinceNow, format: .fixed(precision: 2)) s")
        approvalTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            Self.log.debug("approval check firing")
            alerts.deliver(store.fireDueApprovalWaits())
            scheduleApprovalCheck()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        sweepTask?.cancel()
        approvalTask?.cancel()
        // Remove the socket so hooks fail at once instead of connecting to nothing.
        listener?.stop()
    }
}
