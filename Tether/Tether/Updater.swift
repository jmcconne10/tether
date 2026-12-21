import Observation
import Sparkle

/// Automatic updates with Sparkle (M10 plan, key decision 6; ADR 0007). The feed URL, public key and the signed-feed
/// rules are in `Tether/Info.plist`.
///
/// - Debug builds never start Sparkle, so working on Tether makes no update requests (done-when 6).
/// - Whether to check automatically is Sparkle's own question, asked once on the second launch (open question 3). The
///   menu toggle changes the answer later.
@MainActor
@Observable
final class Updater: NSObject {
    private var controller: SPUStandardUpdaterController?
    /// Mirrors Sparkle's `canCheckForUpdates` (false while a check is already running).
    private(set) var canCheckForUpdates = false
    private var observation: NSKeyValueObservation?

    /// For testing an update locally (M10 plan, step 5): points Sparkle at another feed. Safe to honor in release builds
    /// because the feed and the update must still be signed with Tether's key.
    nonisolated static let testFeedKey = "TetherTestFeedURL"

    var isAvailable: Bool { controller != nil }

    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    func start() {
        #if !DEBUG
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self,
                                                      userDriverDelegate: self)
        self.controller = controller
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
            let can = change.newValue ?? false
            Task { @MainActor in self?.canCheckForUpdates = can }
        }
        #endif
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}

extension Updater: SPUUpdaterDelegate {
    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        UserDefaults.standard.string(forKey: Self.testFeedKey)
    }
}

extension Updater: SPUStandardUserDriverDelegate {
    /// Tether has no Dock icon and no main window, so Sparkle's scheduled update alert would otherwise appear without
    /// warning on top of whatever the user is doing. "Gentle reminders" let Sparkle bring it up politely; Sparkle logs a
    /// warning for background apps that don't opt in.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }
}
