import Foundation
import Observation
import TetherCore

/// The state of Tether's Claude Code hooks, for the menu and the install notice. The file work itself runs
/// off the main thread in ClaudeInstaller (TetherCore), where it's unit tested.
@MainActor
@Observable
final class ClaudeHooks {
    enum Status: Equatable {
        case checking
        case installed
        /// Never installed, or undone/uninstalled. Auto-install won't run again; the menu offers Install.
        case notInstalled
        /// No Claude Code config folder on this Mac.
        case notDetected
        case problem(String)
    }

    private(set) var status: Status = .checking
    /// Called after an automatic install, so the app can show the notice with Undo.
    var onAutoInstall: ((ClaudeInstaller.Change) -> Void)?

    private var installer: ClaudeInstaller?

    /// Discovers Claude Code, then runs the launch-time install or repair.
    func start(helperPath: String) {
        Task {
            let discovery = await ClaudeEnvironment.discover()
            let installer = ClaudeInstaller(configDir: discovery.configDir,
                                            supportDir: SupportPaths.supportFolder(), helperPath: helperPath,
                                            version: discovery.version)
            self.installer = installer
            let result = await Task.detached { installer.launch() }.value
            switch result {
            case .installed(let change):
                status = .installed
                onAutoInstall?(change)
            case .updated, .unchanged: status = .installed
            case .declined: status = .notInstalled
            case .notDetected: status = .notDetected
            case .refused(let refusal): status = .problem(Self.describe(refusal, path: installer.settingsPath))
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
        } catch let refusal as ClaudeInstaller.Refusal {
            status = .problem(Self.describe(refusal, path: installer.settingsPath))
        } catch {
            status = .problem(error.localizedDescription)
        }
    }

    static func describe(_ refusal: ClaudeInstaller.Refusal, path: String) -> String {
        let name = (path as NSString).abbreviatingWithTildeInPath
        return switch refusal {
        case .malformed: "\(name) isn't valid JSON, so Tether left it untouched."
        case .unexpectedShape(let part): "\(name) has an unexpected \"\(part)\", so Tether left it untouched."
        case .changedSinceRead: "\(name) changed while Tether was editing it. Try again."
        case .fileError(let message): "Couldn't update \(name): \(message)"
        }
    }
}
