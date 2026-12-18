import Foundation

/// One agent's hook config file, as far as HookInstaller needs to know it: where it is, whether the agent is installed,
/// and how to add, repair and remove Tether's hooks in its document. Adding an agent means adding one of these
/// (CLAUDE.md decision 3); the file safety rules (decision 6) live once, in HookInstaller.
public protocol HookConfigFormat: Sendable {
    /// The agent's key in install-state.json, e.g. "claude-code".
    var agent: String { get }
    /// The config file as Tether addresses it (symlinks are followed when writing).
    var configPath: String { get }
    /// File name for backups, e.g. "claude-settings.json" (a timestamp is appended).
    var backupName: String { get }
    /// Whether the agent is on this Mac. First-launch auto-install only runs for detected agents.
    func isDetected() -> Bool
    /// The document with Tether's hooks made current. Pure. Throws `HookConfigShapeError` for a document whose shape
    /// Tether won't touch.
    func installing(into document: OrderedJSON) throws -> OrderedJSON
    /// The document without any of Tether's hooks, everything else kept.
    func removing(from document: OrderedJSON) throws -> OrderedJSON
    /// The events that have a Tether hook, in document order. Describes a change to the user.
    func tetherEvents(in document: OrderedJSON) -> [String]
}

public enum HookConfigShapeError: Error, Equatable, Sendable {
    /// The document doesn't have the structure the agent documents, so Tether refuses to touch it. The string names
    /// the part, e.g. "hooks.Stop".
    case unexpected(String)
}
