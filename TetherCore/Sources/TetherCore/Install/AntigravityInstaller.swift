import Foundation

/// Antigravity's one global hooks file, `~/.gemini/config/hooks.json`, shared by the App, the IDE and the `agy` CLI
/// (decisions register A2). Install it with `HookInstaller(format: AntigravityHookFormat(…), supportDir: …)`.
public struct AntigravityHookFormat: HookConfigFormat {
    public let agent = "antigravity"
    public let backupName = "antigravity-hooks.json"
    /// `~/.gemini`, injected so tests can use a temp folder.
    public let geminiDir: String
    public let helperPath: String

    public init(geminiDir: String, helperPath: String) {
        self.geminiDir = geminiDir
        self.helperPath = helperPath
    }

    public var configPath: String { geminiDir + "/config/hooks.json" }

    /// Each Antigravity product keeps its data in its own folder once it has run. `~/.gemini` alone also belongs to
    /// Gemini CLI, so it isn't enough (decisions register A5).
    public func isDetected() -> Bool {
        ["antigravity", "antigravity-ide", "antigravity-cli"].contains { name in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: geminiDir + "/" + name, isDirectory: &isFolder)
                && isFolder.boolValue
        }
    }

    public func installing(into document: OrderedJSON) throws -> OrderedJSON {
        try AntigravityHookConfig.installing(helperPath: helperPath, into: document)
    }

    public func removing(from document: OrderedJSON) throws -> OrderedJSON {
        try AntigravityHookConfig.removing(from: document)
    }

    public func tetherEvents(in document: OrderedJSON) -> [String] {
        AntigravityHookConfig.tetherEvents(in: document)
    }
}
