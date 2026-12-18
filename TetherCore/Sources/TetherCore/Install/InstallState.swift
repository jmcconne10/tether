import Foundation

/// What Tether has done to one agent's config, kept in `<support>/install-state.json`. The `declined`
/// status is what stops auto-install from ever running again for that agent (CLAUDE.md decision 6).
public struct AgentInstallRecord: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case installed, declined }

    public var status: Status
    /// The config file as Tether addressed it (before resolving symlinks).
    public var configPath: String
    /// The original file, copied before Tether's first change. nil when there was no file.
    public var backupPath: String?
    /// The file bytes Tether last wrote, as a SHA-256 hex string. If the file still has them at Undo time,
    /// nobody else edited it, and Undo restores the backup byte for byte.
    public var writtenSHA256: String?
    public var updatedAt: Date
}

/// Reads and writes install-state.json. A missing or unreadable file means "no records".
public struct InstallStateStore: Sendable {
    public let path: String

    public init(supportDir: String) {
        path = supportDir + "/install-state.json"
    }

    public func record(for agent: String) -> AgentInstallRecord? {
        load()[agent]
    }

    public func setRecord(_ record: AgentInstallRecord, for agent: String) throws {
        var all = load()
        all[agent] = record
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try encoder.encode(["agents": all]).write(to: URL(filePath: path), options: .atomic)
    }

    private func load() -> [String: AgentInstallRecord] {
        guard let data = FileManager.default.contents(atPath: path) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([String: [String: AgentInstallRecord]].self, from: data))?["agents"] ?? [:]
    }
}
