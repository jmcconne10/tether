import CryptoKit
import Foundation

/// Installs, repairs and removes Tether's hooks in one agent's config file, following CLAUDE.md decision 6 and §9
/// decision 2: auto-install once with a notice, back up first, refuse files it can't parse, and never auto-install
/// again after Undo or uninstall. What the file looks like inside is the `HookConfigFormat`'s business.
public struct HookInstaller: Sendable {
    /// What changed in the file, built from its content before and after, for the notice.
    public struct Change: Equatable, Sendable {
        public var path: String
        /// Events that have a Tether hook after the change.
        public var events: [String]
        public var added: [String]
        public var removed: [String]
        /// Tether created the file (there was none), so there's no backup and Undo deletes it.
        public var createdFile = false
    }

    public enum Refusal: Error, Equatable, Sendable {
        /// The file isn't valid JSON. Left untouched.
        case malformed
        /// Valid JSON, but not in the shape the agent documents. Left untouched.
        case unexpectedShape(String)
        /// The agent (or something else) saved the file while we were working. Nothing was written.
        case changedSinceRead
        /// The file, or a folder on the way to it, is a link whose target is missing (e.g. a dotfiles folder on a disk that
        /// isn't mounted). Left untouched: the real file, and Tether's hooks in it, may come back.
        case brokenLink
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

    public let format: any HookConfigFormat
    let supportDir: String
    let files: ConfigFileStore
    let state: InstallStateStore
    let now: @Sendable () -> Date

    public init(format: any HookConfigFormat, supportDir: String, files: ConfigFileStore = ConfigFileStore(),
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.format = format
        self.supportDir = supportDir
        self.files = files
        self.state = InstallStateStore(supportDir: supportDir)
        self.now = now
    }

    public var configPath: String { format.configPath }
    public var record: AgentInstallRecord? { state.record(for: format.agent) }

    /// Runs at every app launch.
    public func launch() -> LaunchResult {
        if let record {
            switch record.status {
            case .declined: return .declined
            case .installed: return refresh(record)
            }
        }
        guard format.isDetected() else { return .notDetected }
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
        let snapshot = try readConfig()
        let before = try snapshot.map(parse) ?? OrderedJSONDocument(value: .object([]))
        let after = try reconciled(before)

        let backupPath = try snapshot.map { try backUp($0.data) }
        let written = after.data()
        try write(written, over: snapshot)
        try state.setRecord(AgentInstallRecord(status: .installed, configPath: configPath, backupPath: backupPath,
                                               writtenSHA256: Self.sha256(written), updatedAt: now()), for: format.agent)
        var change = change(from: before.value, to: after.value)
        change.createdFile = snapshot == nil
        return change
    }

    /// For an existing install: repair the helper path and the event list. It only ever changes hooks that are
    /// already there. If the user removed them (or the whole file) by hand, that's treated as declining, so they
    /// don't come back.
    private func refresh(_ record: AgentInstallRecord) -> LaunchResult {
        do {
            guard let snapshot = try readConfig() else { return markRemovedByUser(record) }
            let before = try parse(snapshot)
            guard !format.tetherEvents(in: before.value).isEmpty else { return markRemovedByUser(record) }
            let after = try reconciled(before)
            let data = after.data()
            guard data != snapshot.data else { return .unchanged }
            try write(data, over: snapshot)
            var updated = record
            // Only advance the hash if nobody else had edited the file since our last write. Otherwise Undo must
            // stay surgical, because restoring the backup would throw away their edit.
            if record.writtenSHA256 == Self.sha256(snapshot.data) { updated.writtenSHA256 = Self.sha256(data) }
            updated.updatedAt = now()
            try state.setRecord(updated, for: format.agent)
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
        try? state.setRecord(declined, for: format.agent)
        return .declined
    }

    /// Undo and Uninstall: removes Tether's hooks and records `declined`, so auto-install never runs again.
    ///
    /// If the file still holds exactly what Tether last wrote, nobody else has edited it, so the original comes
    /// back byte for byte: the backup is restored, or the file is deleted if Tether created it. Otherwise only
    /// Tether's hooks are removed and everyone else's edits stay.
    public func uninstall() throws {
        let previous = record
        if let snapshot = try readConfig() {
            if let previous, previous.status == .installed, previous.writtenSHA256 == Self.sha256(snapshot.data) {
                try restoreOriginal(previous, over: snapshot)
            } else {
                var document = try parse(snapshot)
                // A shape Tether won't edit can't hold its hooks, so there's nothing to remove. Compare values, not bytes:
                // printing the file again would change its layout for nothing.
                if let cleaned = try? format.removing(from: document.value), cleaned != document.value {
                    document.value = cleaned
                    try write(document.data(), over: snapshot)
                }
            }
        }
        try state.setRecord(AgentInstallRecord(status: .declined, configPath: configPath,
                                               backupPath: previous?.backupPath, writtenSHA256: nil, updatedAt: now()),
                            for: format.agent)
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

    private func readConfig() throws -> FileSnapshot? {
        do {
            return try files.read(configPath)
        } catch ConfigFileStore.Failure.brokenLink {
            throw Refusal.brokenLink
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

    /// The document with Tether's hooks made current by the format.
    private func reconciled(_ document: OrderedJSONDocument) throws -> OrderedJSONDocument {
        var result = document
        do {
            result.value = try format.installing(into: document.value)
        } catch HookConfigShapeError.unexpected(let part) {
            throw Refusal.unexpectedShape(part)
        }
        return result
    }

    private func write(_ data: Data, over snapshot: FileSnapshot?) throws {
        do {
            if let snapshot {
                try files.write(data, replacing: snapshot)
            } else {
                // The agent is installed but its config folder may not exist yet (e.g. ~/.gemini/config).
                let folder = (configPath as NSString).deletingLastPathComponent
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o755])
                try files.create(data, at: configPath)
            }
        } catch ConfigFileStore.Failure.changedSinceRead, ConfigFileStore.Failure.alreadyExists {
            throw Refusal.changedSinceRead
        } catch {
            throw Refusal.fileError(error.localizedDescription)
        }
    }

    /// Copies the original file to `<support>/backups/<backupName>.<timestamp>` (owner-only).
    private func backUp(_ data: Data) throws -> String {
        let folder = supportDir + "/backups"
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let stamp = now().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)
                .dateSeparator(.dash).timeSeparator(.omitted))
            var path = "\(folder)/\(format.backupName).\(stamp)"
            var counter = 2
            while FileManager.default.fileExists(atPath: path) {
                path = "\(folder)/\(format.backupName).\(stamp)-\(counter)"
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
        let old = format.tetherEvents(in: before), new = format.tetherEvents(in: after)
        return Change(path: configPath, events: new, added: new.filter { !old.contains($0) },
                      removed: old.filter { !new.contains($0) })
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
