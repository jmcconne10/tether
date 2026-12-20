import Foundation

/// Adds, repairs and removes Tether's hooks in a Claude Code settings document (CLAUDE.md decision 6). Pure:
/// document in, document out. Reading and writing the file is ConfigFileStore's job.
public enum ClaudeHookConfig {
    /// The hook command for a helper path. Fails open when the helper is gone (CLAUDE.md decision 2).
    /// The path is single-quoted for `sh`, so spaces, `$` and backslashes are literal; a single quote inside it
    /// becomes `'\''` (close the quote, an escaped quote, reopen).
    /// `extraArguments` must be plain words (e.g. `--event Stop`): they're added unquoted.
    public static func command(helperPath: String, agent: String = "claude-code", extraArguments: [String] = []) -> String {
        let quoted = "'" + helperPath.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        let arguments = ([agent] + extraArguments).joined(separator: " ")
        return #"f=\#(quoted); [ -x "$f" ] || exit 0; exec "$f" \#(arguments)"#
    }

    /// Tether's hooks are recognized by the helper's location inside an app bundle, whatever the bundle's path,
    /// so a moved or renamed app's entries are still found (and repaired or removed).
    public static func isTetherCommand(_ command: String) -> Bool {
        command.contains(helperBundleSuffix)
    }

    static let helperBundleSuffix = ".app/Contents/Helpers/tether-hook"

    public typealias ShapeError = HookConfigShapeError

    /// Makes Tether's hooks exactly `events`. In each wanted event the first Tether hook is kept, rewritten if
    /// its helper path changed; an event without one gets a new matcher-less group at the end. Tether hooks in
    /// other events, and duplicates, are removed. Nothing else changes, so running it again changes nothing.
    public static func installing(events: [String], helperPath: String, into document: OrderedJSON) throws -> OrderedJSON {
        guard case .object = document else { throw ShapeError.unexpected("top level") }
        var document = document
        let existing = document["hooks"]
        guard case .object(let members) = existing ?? .object([]) else { throw ShapeError.unexpected("hooks") }
        var hooks = OrderedJSON.object(members)
        var removedAny = false

        for key in members.map(\.key) {
            let wanted = events.contains(key)
            guard case .array(let groups) = hooks[key] else {
                if wanted { throw ShapeError.unexpected("hooks.\(key)") }
                continue  // not ours to judge; Claude Code reports a malformed event itself
            }
            let hook = tetherHook(event: key, helperPath: helperPath)
            var result = reconcile(groups, replacement: wanted ? hook : nil)
            if wanted && !result.replaced { result.groups.append(group(hook)) }
            removedAny = removedAny || result.removed
            // Drop a list only if removing our hooks emptied it; the user's own empty list stays.
            hooks[key] = result.groups.isEmpty && result.removed ? nil : .array(result.groups)
        }
        for event in events where hooks[event] == nil {
            hooks[event] = .array([group(tetherHook(event: event, helperPath: helperPath))])
        }

        if case .object(let final) = hooks, final.isEmpty, existing == nil || removedAny {
            document["hooks"] = nil  // don't leave an empty "hooks" we created or emptied
        } else {
            document["hooks"] = hooks
        }
        return document
    }

    /// Removes every Tether hook, keeping everything else (CLAUDE.md decision 6: uninstall restores the file
    /// apart from Tether's entries).
    public static func removing(from document: OrderedJSON) throws -> OrderedJSON {
        // Installing no events removes every Tether hook and nothing else. The helper path is unused.
        try installing(events: [], helperPath: "", into: document)
    }

    /// The events that have a Tether hook, in document order. Used to describe a change to the user.
    public static func tetherEvents(in document: OrderedJSON) -> [String] {
        guard case .object(let events) = document["hooks"] else { return [] }
        return events.filter { member in
            guard case .array(let groups) = member.value else { return false }
            return groups.contains { group in
                guard case .array(let hooks) = group["hooks"] else { return false }
                return hooks.contains(where: isTetherHook)
            }
        }.map(\.key)
    }

    /// Walks one event's groups. The first Tether hook becomes `replacement` (or is removed when nil); every
    /// later Tether hook is removed. A group emptied by a removal is dropped. Items of unexpected shape aren't
    /// ours and are left as they are.
    private static func reconcile(_ groups: [OrderedJSON], replacement: OrderedJSON?)
        -> (groups: [OrderedJSON], replaced: Bool, removed: Bool) {
        var replaced = false, removed = false
        var result: [OrderedJSON] = []
        for var group in groups {
            guard case .array(let hooks) = group["hooks"] else { result.append(group); continue }
            var kept: [OrderedJSON] = []
            var removedHere = false
            for hook in hooks {
                guard isTetherHook(hook) else { kept.append(hook); continue }
                if let replacement, !replaced {
                    kept.append(replacement)
                    replaced = true
                } else {
                    removedHere = true
                }
            }
            removed = removed || removedHere
            if kept.isEmpty && removedHere { continue }
            group["hooks"] = .array(kept)
            result.append(group)
        }
        return (result, replaced, removed)
    }

    static func isTetherHook(_ hook: OrderedJSON) -> Bool {
        guard case .string("command") = hook["type"], case .string(let command) = hook["command"] else { return false }
        return isTetherCommand(command)
    }

    static func group(_ hook: OrderedJSON) -> OrderedJSON {
        .object([.init("hooks", .array([hook]))])
    }

    /// `{"type": "command", "command": …, "timeout": 5}`, placed in a group with no matcher, so it fires for
    /// every tool and notification type. The 5 s timeout bounds the helper; it normally finishes in milliseconds.
    /// `PermissionRequest` is the exception: its helper waits for the user's answer (M9), and gives up before this timeout.
    static func tetherHook(event: String, helperPath: String) -> OrderedJSON {
        let waits = event == "PermissionRequest"
        return .object([
            .init("type", .string("command")),
            .init("command", .string(command(helperPath: helperPath, extraArguments: waits ? ["--wait"] : []))),
            .init("timeout", .number(waits ? "600" : "5")),
        ])
    }
}
