import Darwin
import Foundation

/// A config file as read: its bytes plus what's needed to write it back safely.
public struct FileSnapshot: Sendable, Equatable {
    /// The path as given, which may be a symlink (dotfile managers link ~/.claude/settings.json elsewhere).
    public var path: String
    /// The file actually holding the bytes. Writes go here so the symlink survives.
    public var realPath: String
    public var data: Data
    public var permissions: Int
}

/// Reads and writes other tools' config files under CLAUDE.md decision 6: follow symlinks to the real file,
/// keep its permissions, write atomically, and never overwrite a change made since it was read.
public struct ConfigFileStore: Sendable {
    public enum Failure: Error, Equatable {
        /// The file changed between our read and our write (e.g. Claude Code saved it). Nothing was written.
        case changedSinceRead
        case alreadyExists
        /// The path, or a folder on the way to it, is a symlink whose target is missing.
        case brokenLink
    }

    public init() {}

    /// nil when there's no file at `path`. Throws `brokenLink` if a symlink on the way there leads nowhere, because then the
    /// file may only be out of reach.
    public func read(_ path: String) throws -> FileSnapshot? {
        let realPath = URL(filePath: path).resolvingSymlinksInPath().path
        guard FileManager.default.fileExists(atPath: realPath) else {
            if Self.hasBrokenLink(path) { throw Failure.brokenLink }
            return nil
        }
        let data = try Data(contentsOf: URL(filePath: realPath))
        let attributes = try FileManager.default.attributesOfItem(atPath: realPath)
        let permissions = (attributes[.posixPermissions] as? Int) ?? 0o644
        return FileSnapshot(path: path, realPath: realPath, data: data, permissions: permissions)
    }

    /// Atomically replaces the file `snapshot` was read from, keeping its permissions. The new bytes go to a
    /// temp file in the same folder, which is then renamed over the original, so a reader sees the old file
    /// or the new one, never half of each.
    public func write(_ data: Data, replacing snapshot: FileSnapshot) throws {
        try checkUnchanged(snapshot)
        let temp = try writeTemp(data, nextTo: snapshot.realPath, permissions: snapshot.permissions)
        // Check again right before the rename to keep the window for a concurrent save as small as possible.
        do {
            try checkUnchanged(snapshot)
            try posix(rename(temp, snapshot.realPath))
        } catch {
            unlink(temp)
            throw error
        }
    }

    /// Creates a new file. Fails if one appeared in the meantime.
    public func create(_ data: Data, at path: String, permissions: Int = 0o644) throws {
        let temp = try writeTemp(data, nextTo: path, permissions: permissions)
        // link() fails with EEXIST instead of replacing, unlike rename(), so a file that appeared is kept.
        defer { unlink(temp) }
        guard link(temp, path) == 0 else {
            if errno == EEXIST { throw Failure.alreadyExists }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// Deletes the file `snapshot` was read from, if it hasn't changed since.
    public func delete(_ snapshot: FileSnapshot) throws {
        try checkUnchanged(snapshot)
        try posix(unlink(snapshot.realPath))
    }

    /// Checks `path` and each folder above it for a symlink whose target doesn't exist.
    private static func hasBrokenLink(_ path: String) -> Bool {
        var path = path
        while path.count > 1 {
            // fileExists follows links, so a link that "doesn't exist" is one with a missing target.
            let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
            if isLink, !FileManager.default.fileExists(atPath: path) { return true }
            path = (path as NSString).deletingLastPathComponent
        }
        return false
    }

    private func checkUnchanged(_ snapshot: FileSnapshot) throws {
        guard FileManager.default.contents(atPath: snapshot.realPath) == snapshot.data else {
            throw Failure.changedSinceRead
        }
    }

    /// Writes `data` to a new hidden file next to `path` with the given permissions and returns its path.
    private func writeTemp(_ data: Data, nextTo path: String, permissions: Int) throws -> String {
        let url = URL(filePath: path)
        let temp = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).tether-\(UUID().uuidString)").path
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL, mode_t(permissions))
        try posix(fd)
        defer { close(fd) }
        do {
            try posix(fchmod(fd, mode_t(permissions)))  // open() applies the umask; set the exact bits
            try data.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let written = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                    try posix(written < 0 ? -1 : 0)
                    offset += written
                }
            }
            try posix(fsync(fd))
        } catch {
            unlink(temp)
            throw error
        }
        return temp
    }

    private func posix(_ result: Int32) throws {
        guard result >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
