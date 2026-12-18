import CryptoKit
import Foundation

/// Installs, repairs and removes Tether's Claude Code hooks in `<config dir>/settings.json`, following
/// CLAUDE.md decision 6 and §9 decision 2: auto-install once with a notice, back up first, refuse files it
/// can't parse, and never auto-install again after Undo or uninstall.
public struct ClaudeInstaller: Sendable {
    public static let agent = "claude-code"

    /// What changed in the file, built from its content before and after, for the notice.
    public struct Change: Equatable, Sendable {
        public var path: String
        /// Events that have a Tether hook after the change.
        public var events: [String]
        public var added: [String]
        public var removed: [String]
    }

    public enum Refusal: Error, Equatable, Sendable {
        /// settings.json isn't valid JSON. Left untouched.
        case malformed
        /// Valid JSON, but not in the shape Claude Code documents. Left untouched.
        case unexpectedShape(String)
        /// Claude Code (or something else) saved the file while we were working. Nothing was written.
        case changedSinceRead
        case fileError(String)
    }

    public enum LaunchResult: Equatable, Sendable {
        case installed(Change)
        case updated(Change)
        case unchanged
        case declined
        case notDetected
        case refused(Refusal)
    }

    public let configDir: String
    public let helperPath: String
    public let version: ClaudeVersion?
    let supportDir: String
    let files: ConfigFileStore
    let state: InstallStateStore
    let now: @Sendable () -> Date

    public init(configDir: String, supportDir: String, helperPath: String, version: ClaudeVersion?,
                files: ConfigFileStore = ConfigFileStore(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.configDir = configDir
        self.supportDir = supportDir
        self.helperPath = helperPath
        self.version = version
        self.files = files
        self.state = InstallStateStore(supportDir: supportDir)
        self.now = now
    }

    public var settingsPath: String { configDir + "/settings.json" }
    public var record: AgentInstallRecord? { state.record(for: Self.agent) }

    /// Runs at every app launch.
    public func launch() -> LaunchResult {
        if let record {
            switch record.status {
            case .declined: return .declined
            case .installed: return refresh(record)
            }
        }
        // Claude Code is "detected" when its config folder exists.
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: configDir, isDirectory: &isFolder), isFolder.boolValue else {
            return .notDetected
        }
        do {
            return .installed(try install())
        } catch let refusal as Refusal {
            return .refused(refusal)
        } catch {
            return .refused(.fileError(error.localizedDescription))
        }
    }

    /// Installs (or reinstalls, after a decline) and records it. Backs up the current file first.
    @discardableResult
    public func install() throws -> Change {
        let snapshot = try readSettings()
        let before = try snapshot.map(parse) ?? OrderedJSONDocument(value: .object([]))
        let after = try reconciled(before)

        let backupPath = try snapshot.map { try backUp($0.data) }
        let written = after.data()
        try write(written, over: snapshot)
        try state.setRecord(AgentInstallRecord(status: .installed, configPath: settingsPath, backupPath: backupPath,
                                               writtenSHA256: Self.sha256(written), updatedAt: now()), for: Self.agent)
        return change(from: before.value, to: after.value)
    }

    /// For an existing install: repair the helper path and add or drop events for the current Claude Code
    /// version. It only ever changes hooks that are already there. If the user removed them (or the whole
    /// file) by hand, that's treated as declining, so they don't come back.
    private func refresh(_ record: AgentInstallRecord) -> LaunchResult {
        do {
            guard let snapshot = try readSettings() else { return markRemovedByUser(record) }
            let before = try parse(snapshot)
            guard !ClaudeHookConfig.tetherEvents(in: before.value).isEmpty else { return markRemovedByUser(record) }
            let after = try reconciled(before)
            let data = after.data()
            guard data != snapshot.data else { return .unchanged }
            try write(data, over: snapshot)
            var updated = record
            // Only advance the hash if nobody else had edited the file since our last write. Otherwise Undo must
            // stay surgical, because restoring the backup would throw away their edit.
            if record.writtenSHA256 == Self.sha256(snapshot.data) { updated.writtenSHA256 = Self.sha256(data) }
            updated.updatedAt = now()
            try state.setRecord(updated, for: Self.agent)
            return .updated(change(from: before.value, to: after.value))
        } catch let refusal as Refusal {
            return .refused(refusal)
        } catch {
            return .refused(.fileError(error.localizedDescription))
        }
    }

    private func markRemovedByUser(_ record: AgentInstallRecord) -> LaunchResult {
        var declined = record
        declined.status = .declined
        declined.writtenSHA256 = nil
        declined.updatedAt = now()
        try? state.setRecord(declined, for: Self.agent)
        return .declined
    }

    /// Undo and Uninstall: removes Tether's hooks and records `declined`, so auto-install never runs again.
    ///
    /// If the file still holds exactly what Tether last wrote, nobody else has edited it, so the original comes
    /// back byte for byte: the backup is restored, or the file is deleted if Tether created it. Otherwise only
    /// Tether's hooks are removed and everyone else's edits stay.
    public func uninstall() throws {
        let previous = record
        if let snapshot = try readSettings() {
            if let previous, previous.status == .installed, previous.writtenSHA256 == Self.sha256(snapshot.data) {
                try restoreOriginal(previous, over: snapshot)
            } else {
                var document = try parse(snapshot)
                document.value = (try? ClaudeHookConfig.removing(from: document.value)) ?? document.value
                let data = document.data()
                if data != snapshot.data { try write(data, over: snapshot) }
            }
        }
        try state.setRecord(AgentInstallRecord(status: .declined, configPath: settingsPath,
                                               backupPath: previous?.backupPath, writtenSHA256: nil, updatedAt: now()),
                            for: Self.agent)
    }

    private func restoreOriginal(_ record: AgentInstallRecord, over snapshot: FileSnapshot) throws {
        do {
            if let backupPath = record.backupPath {
                try files.write(try Data(contentsOf: URL(filePath: backupPath)), replacing: snapshot)
            } else {
                try files.delete(snapshot)  // there was no file before Tether created it
            }
        } catch ConfigFileStore.Failure.changedSinceRead {
            throw Refusal.changedSinceRead
        } catch {
            throw Refusal.fileError(error.localizedDescription)
        }
    }

    // MARK: helpers

    private func readSettings() throws -> FileSnapshot? {
        do {
            return try files.read(settingsPath)
        } catch {
            throw Refusal.fileError(error.localizedDescription)
        }
    }

    private func parse(_ snapshot: FileSnapshot) throws -> OrderedJSONDocument {
        do {
            return try OrderedJSONDocument(data: snapshot.data)
        } catch {
            throw Refusal.malformed
        }
    }

    /// The document with Tether's hooks set to the events this Claude Code version supports.
    private func reconciled(_ document: OrderedJSONDocument) throws -> OrderedJSONDocument {
        var result = document
        do {
            result.value = try ClaudeHookConfig.installing(events: ClaudeHookEvents.events(for: version),
                                                           helperPath: helperPath, into: document.value)
        } catch ClaudeHookConfig.ShapeError.unexpected(let part) {
            throw Refusal.unexpectedShape(part)
        }
        return result
    }

    private func write(_ data: Data, over snapshot: FileSnapshot?) throws {
        do {
            if let snapshot {
                try files.write(data, replacing: snapshot)
            } else {
                try files.create(data, at: settingsPath)
            }
        } catch ConfigFileStore.Failure.changedSinceRead, ConfigFileStore.Failure.alreadyExists {
            throw Refusal.changedSinceRead
        } catch {
            throw Refusal.fileError(error.localizedDescription)
        }
    }

    /// Copies the original file to `<support>/backups/claude-settings.json.<timestamp>` (owner-only).
    private func backUp(_ data: Data) throws -> String {
        let folder = supportDir + "/backups"
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let stamp = now().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)
                .dateSeparator(.dash).timeSeparator(.omitted))
            var path = "\(folder)/claude-settings.json.\(stamp)"
            var counter = 2
            while FileManager.default.fileExists(atPath: path) {
                path = "\(folder)/claude-settings.json.\(stamp)-\(counter)"
                counter += 1
            }
            try data.write(to: URL(filePath: path), options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            return path
        } catch {
            throw Refusal.fileError(error.localizedDescription)
        }
    }

    private func change(from before: OrderedJSON, to after: OrderedJSON) -> Change {
        let old = ClaudeHookConfig.tetherEvents(in: before), new = ClaudeHookConfig.tetherEvents(in: after)
        return Change(path: settingsPath, events: new, added: new.filter { !old.contains($0) },
                      removed: old.filter { !new.contains($0) })
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
