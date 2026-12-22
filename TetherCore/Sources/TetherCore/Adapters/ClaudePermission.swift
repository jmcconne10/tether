import Foundation

/// Builds what the notch shows for a Claude Code `PermissionRequest` (docs/protocol.md §4).
enum ClaudePermission {
    /// Longer requests aren't offered: nobody reviews this much text in the notch, and the terminal's prompt is there.
    static let maxDetailLength = 20_000

    /// Claude needs more than a yes for these (the answers, or a read of the plan), so the notch only alerts.
    private static let notAnswerable: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    static func request(id: UUID, fields: [String: JSONValue]) -> TetherEvent.Request? {
        guard let tool = fields["tool_name"]?.stringValue, !notAnswerable.contains(tool),
              case .object(let input) = fields["tool_input"] else { return nil }
        let detail = detail(of: input)
        guard detail.count <= maxDetailLength else { return nil }
        let once = TetherEvent.Request(id: id, options: [.allow, .deny], detail: detail)
        let suggested = suggestedRules(in: fields)
        guard !suggested.isEmpty else { return once }
        let always = suggested.map(\.scope).uniqued().map { scope in
            TetherEvent.AlwaysRules(scope: scope, rules: suggested.filter { $0.scope == scope }.flatMap(\.rules))
        }
        let request = TetherEvent.Request(id: id, options: [.allow, .allowAlways, .deny], detail: detail, always: always)
        // Rules too long to review: leave Always to the terminal, but the request itself can still be answered.
        return request.reviewText.count <= maxDetailLength ? request : once
    }

    /// Claude Code's answer format (https://code.claude.com/docs/en/hooks, PermissionRequest decision control).
    static func reply(_ decision: PermissionDecision, fields: [String: JSONValue]) -> Data? {
        var answer: [String: JSONValue]
        switch decision {
        case .allow:
            answer = ["behavior": .string("allow")]
        case .allowAlways:
            let rules = suggestedRules(in: fields)
            guard !rules.isEmpty else { return nil }
            answer = ["behavior": .string("allow"), "updatedPermissions": .array(rules.map(\.entry))]
        case .deny:
            // No `interrupt`: Claude may try another way, and the user can still stop it.
            answer = ["behavior": .string("deny"), "message": .string("The user denied this in Tether.")]
        }
        let output = JSONValue.object(["hookSpecificOutput": .object([
            "hookEventName": .string("PermissionRequest"), "decision": .object(answer),
        ])])
        return try? JSONEncoder().encode(output)
    }

    /// The suggestions "Always" returns: only rules that allow, and only ones Tether can describe in full. Claude also
    /// suggests mode changes and extra folders, which allow far more than the request on screen (M9 plan, decision 4).
    private static func suggestedRules(in fields: [String: JSONValue])
        -> [(entry: JSONValue, rules: [String], scope: String)] {
        guard case .array(let suggestions) = fields["permission_suggestions"] else { return [] }
        return suggestions.compactMap { entry in
            guard case .object(let suggestion) = entry, suggestion["type"]?.stringValue == "addRules",
                  suggestion["behavior"]?.stringValue == "allow",
                  let scope = suggestion["destination"]?.stringValue.flatMap({ scopes[$0] }),
                  case .array(let rules) = suggestion["rules"], !rules.isEmpty else { return nil }
            let names = rules.compactMap(describe)
            return names.count == rules.count ? (entry, names, scope) : nil
        }
    }

    private static let scopes = ["session": "this session", "localSettings": "this project",
                                 "projectSettings": "this project, for everyone", "userSettings": "all projects"]

    /// A rule the way Claude Code writes it, e.g. "Bash(npm test)".
    private static func describe(_ rule: JSONValue) -> String? {
        guard case .object(let fields) = rule, let tool = fields["toolName"]?.stringValue else { return nil }
        switch fields["ruleContent"] {
        case nil: return visible(tool)
        case .string(let content): return visible("\(tool)(\(content))")
        default: return nil
        }
    }

    /// The tool's whole input: what will run or be written first, then every other field by name, because a field like
    /// `dangerouslyDisableSandbox` matters as much as the command.
    static func detail(of input: [String: JSONValue]) -> String {
        var rest = input
        var parts: [String] = []
        for key in ["command", "file_path", "url"] {
            if let value = rest[key]?.stringValue {
                parts.append(visible(value))
                rest[key] = nil
                break
            }
        }
        for (key, value) in rest.sorted(by: { $0.key < $1.key }) {
            parts.append(visible("\(key): \(text(of: value))"))
        }
        return parts.joined(separator: "\n\n")
    }

    private static func text(of value: JSONValue) -> String {
        if let string = value.stringValue { return string }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "?"
    }

    /// Escapes characters that are invisible, reorder text or only look like a space, so a command can't hide part of
    /// itself. Newlines and tabs stay.
    static func visible(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\t" || scalar == " " || !isHidden(scalar) {
                result.append(scalar)
            } else {
                result.append(contentsOf: "\\u{\(String(scalar.value, radix: 16, uppercase: true))}".unicodeScalars)
            }
        }
        return String(result)
    }

    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isDefaultIgnorableCodePoint || scalar.value == 0x2800 { return true }  // 2800: blank braille
        return switch scalar.properties.generalCategory {
        case .control, .format, .spaceSeparator, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned, .surrogate:
            true
        default: false
        }
    }
}

extension Array where Element: Hashable {
    /// Without repeats, in the original order.
    fileprivate func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
