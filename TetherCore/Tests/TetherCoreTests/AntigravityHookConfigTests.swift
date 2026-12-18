import Foundation
import Testing
@testable import TetherCore

// The "tether" entry follows the hooks.json schema in docs/research.md §4.2 and plan decision 9: matcher groups for the
// tool events, direct handler arrays for the others, each command passing its event name (decisions register A1).
@Suite struct AntigravityHookConfigTests {
    static let helper = "/Applications/Tether.app/Contents/Helpers/tether-hook"

    static func command(_ event: String, helper: String = helper) -> String {
        #"f='\#(helper)'; [ -x "$f" ] || exit 0; exec "$f" antigravity --event \#(event)"#
    }

    /// The expected entry, written out by hand.
    static func expectedEntry(helper: String = helper) throws -> OrderedJSON {
        func handler(_ event: String) -> String {
            #"{"type": "command", "command": \#(jsonString(command(event, helper: helper))), "timeout": 5}"#
        }
        return try OrderedJSON.parse("""
        {
          "SessionStart": [\(handler("SessionStart"))],
          "PreInvocation": [\(handler("PreInvocation"))],
          "PreToolUse": [{"matcher": "*", "hooks": [\(handler("PreToolUse"))]}],
          "PostToolUse": [{"matcher": "*", "hooks": [\(handler("PostToolUse"))]}],
          "Stop": [\(handler("Stop"))]
        }
        """)
    }

    static func jsonString(_ text: String) -> String {
        OrderedJSON.string(text).printed()
    }

    @Test("Installing into an empty file adds exactly one \"tether\" entry with five events")
    func installIntoEmpty() throws {
        let result = try AntigravityHookConfig.installing(helperPath: Self.helper, into: .object([]))
        #expect(result == .object([.init("tether", try Self.expectedEntry())]))
        #expect(AntigravityHookConfig.tetherEvents(in: result) == ["SessionStart", "PreInvocation", "PreToolUse",
                                                                   "PostToolUse", "Stop"])
    }

    @Test("Each command runs the helper with the agent and its event, and does nothing when the helper is gone")
    func commandRunsHelper() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ag \(UUID().uuidString.prefix(6))")
        let helper = dir.appending(path: "Tether.app/Contents/Helpers/tether-hook")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "#!/bin/sh\necho \"ran $*\"\n".write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)

        let config = try AntigravityHookConfig.installing(helperPath: helper.path, into: .object([]))
        guard case .array(let groups) = config["tether"]?["PreToolUse"],
              case .array(let hooks) = groups.first?["hooks"],
              case .string(let command) = hooks.first?["command"] else { Issue.record("shape"); return }
        #expect(try ClaudeHookConfigTests().runInShell(command).output == "ran antigravity --event PreToolUse\n")

        let gone = try ClaudeHookConfigTests().runInShell(Self.command("Stop", helper: "/nonexistent/T.app/Contents/Helpers/tether-hook"))
        #expect(gone.status == 0 && gone.output == "")
    }

    /// A user's own hooks.json: another entry before and after where Tether's goes, an `enabled` flag, and a key this
    /// schema doesn't know (a newer Antigravity), all of which must survive untouched.
    static let userFile = """
    {
      "lint": {
        "enabled": false,
        "PostToolUse": [{"matcher": "edit_file", "hooks": [{"type": "command", "command": "npm run lint", "timeout": 60}]}],
        "Stop": [{"type": "command", "command": "say done"}]
      },
      "audit": {"PreToolUse": [{"matcher": "run_command", "hooks": [{"type": "command", "command": "./audit.sh"}]}], "FutureEvent": {"x": 1.50}}
    }
    """

    @Test("The user's entries are kept exactly; Tether's goes at the end")
    func keepsOtherEntries() throws {
        let original = try OrderedJSON.parse(Self.userFile)
        let result = try AntigravityHookConfig.installing(helperPath: Self.helper, into: original)
        guard case .object(let before) = original, case .object(let after) = result else { Issue.record("shape"); return }
        #expect(Array(after.dropLast()) == before)
        #expect(after.last == .init("tether", try Self.expectedEntry()))
    }

    @Test("An outdated entry of ours (moved app, old event list) is rewritten in place; a second run changes nothing")
    func repairsInPlace() throws {
        let old = try OrderedJSON.parse("""
        {"tether": {"Stop": [{"type": "command", "command": \(Self.jsonString(Self.command("Stop", helper: "/old/Tether.app/Contents/Helpers/tether-hook")))}]},
         "lint": {"Stop": []}}
        """)
        let once = try AntigravityHookConfig.installing(helperPath: Self.helper, into: old)
        let twice = try AntigravityHookConfig.installing(helperPath: Self.helper, into: once)
        #expect(once == .object([.init("tether", try Self.expectedEntry()), .init("lint", .object([.init("Stop", .array([]))]))]))
        #expect(twice == once)
    }

    @Test("A \"tether\" entry that doesn't run Tether's helper isn't ours: refuse and leave it")
    func foreignEntryRefused() throws {
        let document = try OrderedJSON.parse(#"{"tether": {"Stop": [{"type": "command", "command": "echo mine"}]}}"#)
        #expect(throws: HookConfigShapeError.unexpected("tether")) {
            try AntigravityHookConfig.installing(helperPath: Self.helper, into: document)
        }
        #expect(AntigravityHookConfig.tetherEvents(in: document) == [])
    }

    @Test("Removing takes out only Tether's entry; a foreign \"tether\" entry stays")
    func removing() throws {
        let original = try OrderedJSON.parse(Self.userFile)
        let installed = try AntigravityHookConfig.installing(helperPath: Self.helper, into: original)
        #expect(try AntigravityHookConfig.removing(from: installed) == original)

        let foreign = try OrderedJSON.parse(#"{"tether": {"Stop": [{"type": "command", "command": "echo mine"}]}}"#)
        #expect(try AntigravityHookConfig.removing(from: foreign) == foreign)
    }

    // A malformed hooks.json is rejected entirely by Antigravity, silently disabling every hook (decisions register A3),
    // so a document that breaks the documented schema is refused, naming the part. Schema: docs/research.md §4.2.
    @Test("A document that breaks the documented schema is refused, naming the part", arguments: [
        (#"[]"#, "top level"),
        (#"{"lint": []}"#, "lint"),
        (#"{"lint": {"enabled": "yes"}}"#, "lint.enabled"),
        (#"{"lint": {"Stop": {}}}"#, "lint.Stop"),
        (#"{"lint": {"Stop": [{"type": "http", "url": "https://example.com"}]}}"#, "lint.Stop"),
        (#"{"lint": {"Stop": [{"type": "command"}]}}"#, "lint.Stop"),
        (#"{"lint": {"Stop": [{"type": "command", "command": "x", "timeout": "5"}]}}"#, "lint.Stop"),
        (#"{"lint": {"PostInvocation": ["say hi"]}}"#, "lint.PostInvocation"),
        (#"{"lint": {"SessionStart": [{"matcher": "*", "hooks": [{"type": "command", "command": "x"}]}]}}"#, "lint.SessionStart"),
        (#"{"lint": {"PreToolUse": [{"type": "command", "command": "x"}]}}"#, "lint.PreToolUse"),
        (#"{"lint": {"PreToolUse": [{"matcher": 5, "hooks": [{"type": "command", "command": "x"}]}]}}"#, "lint.PreToolUse"),
        (#"{"lint": {"PostToolUse": [{"matcher": "*"}]}}"#, "lint.PostToolUse"),
        (#"{"lint": {"PostToolUse": [{"matcher": "*", "hooks": [{"type": "command", "command": 1}]}]}}"#, "lint.PostToolUse"),
    ])
    func refusesBadSchema(text: String, part: String) throws {
        let document = try OrderedJSON.parse(text)
        #expect(throws: HookConfigShapeError.unexpected(part)) {
            try AntigravityHookConfig.installing(helperPath: Self.helper, into: document)
        }
    }

    @Test("Keys the schema doesn't define are allowed, so a newer Antigravity doesn't cause refusals", arguments: [
        #"{"lint": {"FutureEvent": 7, "description": "x"}}"#,
        #"{"lint": {"PreToolUse": [{"hooks": [{"type": "command", "command": "x", "timeout": 30, "note": "n"}]}]}}"#,
        #"{"lint": {"enabled": true, "Stop": []}}"#,
        #"{}"#,
    ])
    func allowsUnknownKeys(text: String) throws {
        let result = try AntigravityHookConfig.installing(helperPath: Self.helper, into: try OrderedJSON.parse(text))
        #expect(result["tether"] == (try Self.expectedEntry()))
    }
}
