import Foundation
import Observation
import TetherCore

/// The state of Tether's hooks for one agent, for the menu and the install notice. The file work itself runs off
/// the main thread in HookInstaller (TetherCore), where it's unit tested.
@MainActor
@Observable
final class AgentHooks {
    enum Status: Equatable {
        case checking
        case installed
        /// Never installed, or undone/uninstalled. Auto-install won't run again; the menu offers Install.
        case notInstalled
        /// The agent isn't on this Mac.
        case notDetected
        case problem(String)
    }

    /// "Claude Code", "Antigravity": for the menu and the notice.
    let displayName: String
    private(set) var status: Status = .checking
    /// Called after an automatic install, so the app can show the notice with Undo.
    var onAutoInstall: ((HookInstaller.Change, AgentHooks) -> Void)?

    private var installer: HookInstaller?

    init(displayName: String) {
        self.displayName = displayName
    }

    /// Builds the installer (which may need discovery, e.g. Claude Code's version), then runs the launch-time
    /// install or repair.
    func start(makeInstaller: @escaping @Sendable () async -> HookInstaller) {
        Task {
            let installer = await makeInstaller()
            self.installer = installer
            let result = await Task.detached { installer.launch() }.value
            switch result {
            case .installed(let change):
                status = .installed
                onAutoInstall?(change, self)
            case .updated, .unchanged: status = .installed
            case .declined: status = .notInstalled
            case .notDetected: status = .notDetected
            case .refused(let refusal): status = .problem(Self.describe(refusal, path: installer.configPath))
            }
        }
    }

    func reportMissingHelper() {
        status = .problem("The tether-hook helper is missing from Tether.app. Reinstall Tether.")
    }

    func install() async {
        guard let installer else { return }
        await perform { try installer.install() }
    }

    /// Undo and Uninstall are the same action: remove our hooks and never auto-install again.
    func uninstall() async -> Bool {
        guard let installer else { return false }
        await perform { try installer.uninstall() }
        return status == .notInstalled
    }

    private func perform(_ work: @escaping @Sendable () throws -> Void) async {
        guard let installer else { return }
        do {
            try await Task.detached { try work() }.value
            status = installer.record?.status == .installed ? .installed : .notInstalled
        } catch let refusal as HookInstaller.Refusal {
            status = .problem(Self.describe(refusal, path: installer.configPath))
        } catch {
            status = .problem(error.localizedDescription)
        }
    }

    static func describe(_ refusal: HookInstaller.Refusal, path: String) -> String {
        let name = (path as NSString).abbreviatingWithTildeInPath
        return switch refusal {
        case .malformed: "\(name) isn't valid JSON, so Tether left it untouched."
        case .unexpectedShape(let part): "\(name) has an unexpected \"\(part)\", so Tether left it untouched."
        case .changedSinceRead: "\(name) changed while Tether was editing it. Try again."
        case .brokenLink: "\(name) is a link to something that isn't there, so Tether left it untouched."
        case .fileError(let message): "Couldn't update \(name): \(message)"
        }
    }
}
