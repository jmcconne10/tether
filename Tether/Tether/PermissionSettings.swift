import Foundation
import Observation

/// The "Approve from Notch" setting (on by default). Off, permission requests only alert and Claude's own prompt decides.
@MainActor
@Observable
final class PermissionSettings {
    private static let key = "approveFromNotch"

    var approveFromNotch: Bool {
        didSet { UserDefaults.standard.set(approveFromNotch, forKey: Self.key) }
    }

    init() {
        UserDefaults.standard.register(defaults: [Self.key: true])
        approveFromNotch = UserDefaults.standard.bool(forKey: Self.key)
    }
}
