import Foundation

/// Claude Code's `<config dir>/settings.json` (respecting `CLAUDE_CONFIG_DIR`). Hooks are gated on the installed
/// Claude Code version, because older versions reject unknown event names (ClaudeHookEvents).
public struct ClaudeHookFormat: HookConfigFormat {
    public let agent = "claude-code"
    public let backupName = "claude-settings.json"
    public let configDir: String
    public let helperPath: String
    public let version: ClaudeVersion?

    public var configPath: String { configDir + "/settings.json" }

    /// Claude Code is "detected" when its config folder exists.
    public func isDetected() -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: configDir, isDirectory: &isFolder) && isFolder.boolValue
    }

    public func installing(into document: OrderedJSON) throws -> OrderedJSON {
        try ClaudeHookConfig.installing(events: ClaudeHookEvents.events(for: version), helperPath: helperPath,
                                        into: document)
    }

    public func removing(from document: OrderedJSON) throws -> OrderedJSON {
        try ClaudeHookConfig.removing(from: document)
    }

    public func tetherEvents(in document: OrderedJSON) -> [String] {
        ClaudeHookConfig.tetherEvents(in: document)
    }
}

/// Tether's Claude Code hooks: `HookInstaller` with `ClaudeHookFormat`. Kept as its own type so the app and the M3
/// tests keep their API.
public struct ClaudeInstaller: Sendable {
    public static let agent = "claude-code"
    public typealias Change = HookInstaller.Change
    public typealias Refusal = HookInstaller.Refusal
    public typealias LaunchResult = HookInstaller.LaunchResult

    public let installer: HookInstaller
    private let format: ClaudeHookFormat

    public init(configDir: String, supportDir: String, helperPath: String, version: ClaudeVersion?,
                files: ConfigFileStore = ConfigFileStore(), now: @escaping @Sendable () -> Date = { Date() }) {
        format = ClaudeHookFormat(configDir: configDir, helperPath: helperPath, version: version)
        installer = HookInstaller(format: format, supportDir: supportDir, files: files, now: now)
    }

    public var configDir: String { format.configDir }
    public var helperPath: String { format.helperPath }
    public var version: ClaudeVersion? { format.version }
    public var settingsPath: String { format.configPath }
    public var record: AgentInstallRecord? { installer.record }

    public func launch() -> LaunchResult { installer.launch() }
    @discardableResult public func install() throws -> Change { try installer.install() }
    public func uninstall() throws { try installer.uninstall() }
}
