import Foundation

/// Adds, repairs and removes Tether's one top-level `"tether"` entry in Antigravity's hooks.json (plan decision 9;
/// docs/antigravity-decisions.md A2). Pure: document in, document out.
public enum AntigravityHookConfig {
    public static let entryName = "tether"

    /// The hooked events, in the order they're written. No PostInvocation: the adapter ignores it, and it would launch
    /// the helper after every model call for nothing (decisions register A4).
    public static let events = ["SessionStart", "PreInvocation", "PreToolUse", "PostToolUse", "Stop"]

    /// Events that take `[{matcher, hooks: [handler]}]`; the others take a direct array of handlers (research §4.2).
    static let matcherEvents: Set<String> = ["PreToolUse", "PostToolUse"]

    /// Makes the `"tether"` entry exactly current, in place if it exists, else at the end. Everything else stays.
    public static func installing(helperPath: String, into document: OrderedJSON) throws -> OrderedJSON {
        try validate(document)
        // Someone else's entry with our name: never overwrite it.
        if let existing = document[entryName], !isOurs(existing) { throw HookConfigShapeError.unexpected(entryName) }
        var document = document
        document[entryName] = entry(helperPath: helperPath)
        try validate(document)  // a last check that what we write is something Antigravity accepts
        return document
    }

    /// Removes Tether's entry; anything else, including a "tether" entry that isn't ours, stays.
    public static func removing(from document: OrderedJSON) throws -> OrderedJSON {
        guard let existing = document[entryName], isOurs(existing) else { return document }
        var document = document
        document[entryName] = nil
        return document
    }

    /// The events in Tether's entry, in document order. Empty when there's no entry of ours.
    public static func tetherEvents(in document: OrderedJSON) -> [String] {
        guard let entry = document[entryName], isOurs(entry), case .object(let members) = entry else { return [] }
        return members.map(\.key).filter { $0 != "enabled" }
    }

    /// An entry is ours if any hook in it runs Tether's helper (CLAUDE.md decision 6).
    static func isOurs(_ entry: OrderedJSON) -> Bool {
        guard case .object(let members) = entry else { return false }
        return members.contains { member in
            guard case .array(let items) = member.value else { return false }
            return items.contains { item in
                let handlers: [OrderedJSON] = if case .array(let hooks) = item["hooks"] { hooks } else { [item] }
                return handlers.contains(where: ClaudeHookConfig.isTetherHook)
            }
        }
    }

    static func entry(helperPath: String) -> OrderedJSON {
        .object(events.map { event in
            let handler = OrderedJSON.object([
                .init("type", .string("command")),
                .init("command", .string(ClaudeHookConfig.command(helperPath: helperPath, agent: "antigravity",
                                                                  extraArguments: ["--event", event]))),
                // Bounds the helper, which normally finishes in milliseconds (Antigravity's default is 30 s).
                .init("timeout", .number("5")),
            ])
            let value: OrderedJSON = matcherEvents.contains(event)
                ? .array([.object([.init("matcher", .string("*")), .init("hooks", .array([handler]))])])
                : .array([handler])
            return .init(event, value)
        })
    }

    // MARK: Validation

    /// Antigravity rejects a malformed hooks.json entirely, silently disabling every hook the user has (decisions register
    /// A3). So Tether only edits a document that matches the documented schema (docs/research.md §4.2), and checks its
    /// own result the same way. Keys the schema doesn't define are allowed: a newer Antigravity may add some.
    static func validate(_ document: OrderedJSON) throws {
        guard case .object(let entries) = document else { throw HookConfigShapeError.unexpected("top level") }
        for entry in entries {
            guard case .object(let fields) = entry.value else { throw HookConfigShapeError.unexpected(entry.key) }
            for field in fields {
                let part = "\(entry.key).\(field.key)"
                let valid = switch field.key {
                case "enabled": if case .bool = field.value { true } else { false }
                case let event where matcherEvents.contains(event): isArray(field.value, of: isMatcherGroup)
                case "SessionStart", "PreInvocation", "PostInvocation", "Stop": isArray(field.value, of: isHandler)
                default: true
                }
                if !valid { throw HookConfigShapeError.unexpected(part) }
            }
        }
    }

    private static func isArray(_ value: OrderedJSON, of check: (OrderedJSON) -> Bool) -> Bool {
        guard case .array(let items) = value else { return false }
        return items.allSatisfy(check)
    }

    /// `{"matcher": "<regex>", "hooks": [handler…]}`. The matcher may be left out (not documented either way).
    private static func isMatcherGroup(_ value: OrderedJSON) -> Bool {
        guard case .object = value, let hooks = value["hooks"], isArray(hooks, of: isHandler) else { return false }
        if let matcher = value["matcher"], case .string = matcher { return true }
        return value["matcher"] == nil
    }

    /// `{"type": "command", "command": "…", "timeout": <seconds>}`; only command hooks exist.
    private static func isHandler(_ value: OrderedJSON) -> Bool {
        guard case .object = value, value["type"] == .string("command"), case .string = value["command"] else { return false }
        if let timeout = value["timeout"], case .number = timeout { return true }
        return value["timeout"] == nil
    }
}
