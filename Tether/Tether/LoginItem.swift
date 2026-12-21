import Observation
import os
import ServiceManagement

/// "Open at Login" (M10 plan, key decision 11): on by default, set up once on the first launch from a proper location.
/// The status always comes from `SMAppService`, never a copy of our own, because the user can also change it in System
/// Settings → General → Login Items.
@MainActor
@Observable
final class LoginItem {
    private static let log = Logger(subsystem: "io.github.jmcconne10.tether", category: "login-item")
    /// Set after the first-launch registration, so turning it off is never undone by a later launch.
    private static let setUpKey = "loginItemSetUp"

    private(set) var isEnabled = false

    init() { refresh() }

    func refresh() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    /// The default: on, once. A later launch leaves whatever the user chose.
    func setUpOnFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: Self.setUpKey) else { return refresh() }
        UserDefaults.standard.set(true, forKey: Self.setUpKey)
        setEnabled(true)
    }

    func setEnabled(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Self.log.error("login item \(on ? "register" : "unregister") failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
    }
}
