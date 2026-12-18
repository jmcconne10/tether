import Darwin
import Foundation

/// Saves hook payloads to files for `tether-hook <agent> --record`, a development tool for learning a new
/// agent's hooks from real payloads (M4, the Antigravity spike). Each file is the normal v1 envelope with a
/// `recorded_at_ms` field added at the front: the envelope's `received_at` is whole seconds, too coarse to
/// measure the gap between `PreToolUse` and `PostToolUse`. Recordings hold prompts and tool output, so the
/// folder is 0700 and the files 0600. Every failure is silent, because the helper must never break a hook.
public enum PayloadRecorder {
    /// Writes `<root>/<agent>/<ms>-<hookPID>-<event>.json`. The hook's pid keeps two events recorded in the
    /// same millisecond apart, and an existing file is never overwritten.
    public static func write(envelope: Data, payload: String, agent: String, hookPID: Int32, now: Date,
                             root: String) {
        let folder = root + "/" + agent
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        guard (try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                         attributes: attributes)) != nil,
              envelope.first == UInt8(ascii: "{")
        else { return }

        let ms = Int64((now.timeIntervalSince1970 * 1000).rounded(.down))
        let path = "\(folder)/\(ms)-\(hookPID)-\(eventName(fromPayload: payload)).json"
        var contents = Data(#"{"recorded_at_ms":\#(ms),"#.utf8)
        contents.append(envelope.dropFirst())

        // O_EXCL: fail rather than overwrite.
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = contents.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
    }

    /// The hook's event name, from Antigravity's `hookEventName` or Claude Code's `hook_event_name`, reduced to
    /// letters, digits and underscores so it's safe in a file name. "unknown" when there isn't one.
    static func eventName(fromPayload payload: String) -> String {
        guard case .object(let members) = try? OrderedJSON.parse(payload),
              case .string(let name) = members.first(where: { $0.key == "hookEventName" || $0.key == "hook_event_name" })?.value
        else { return "unknown" }
        let safe = String(name.unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_") }
            .prefix(64).map(Character.init))
        return safe.isEmpty ? "unknown" : safe
    }
}
