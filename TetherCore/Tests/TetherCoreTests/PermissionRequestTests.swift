import Foundation
import Testing
@testable import TetherCore

// Payloads recorded 2026-12-16 and 2026-12-20; what to offer comes from the M9 plan, decisions 4 and 6.
@Suite struct PermissionRequestTests {
    let adapter = ClaudeCodeAdapter()
    let id = UUID(uuidString: "00000000-0000-4000-8000-0000000000ee")!

    func event(_ fixture: String) throws -> TetherEvent {
        try #require(adapter.normalize(try Fixture.envelope("claude-code", fixture), id: id, now: .now))
    }

    @Test("A request that only suggests broad changes offers Allow once and Deny, and shows the whole command")
    func bashRequest() throws {
        let request = try #require(try event("PermissionRequest-Bash").request)
        #expect(request.options == [.allow, .deny])
        #expect(request.detail == """
            touch made-by-claude.txt

            description: Create empty file made-by-claude.txt
            """)
        #expect(request.always == nil)
    }

    /// A PermissionRequest for `tool` with this input and these suggestions (JSON).
    func custom(tool: String = "Bash", input: String, suggestions: String = "[]") throws -> TetherEvent {
        let json = #"{"session_id":"s","hook_event_name":"PermissionRequest","tool_name":"\#(tool)","tool_input":\#(input),"permission_suggestions":\#(suggestions)}"#
        let payload = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try #require(adapter.normalize(Envelope(agent: "claude-code", payload: payload), id: id, now: .now))
    }

    func json(_ data: Data?) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: try #require(data))
    }

    @Test("A suggested rule adds Always, naming the rule and where it's saved")
    func suggestedRuleOffersAlways() throws {
        let request = try #require(try event("PermissionRequest-Bash-rule").request)
        #expect(request.options == [.allow, .allowAlways, .deny])
        #expect(request.always == [.init(scope: "this project", rules: ["Bash(curl -s -o /dev/null https://example.com)"])])
    }

    static func rule(_ content: String, _ destination: String) -> String {
        #"{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"\#(content)"}],"behavior":"allow","destination":"\#(destination)"}"#
    }

    @Test("Rules saved in different places are shown under their own place")
    func rulesGroupedByScope() throws {
        let suggestions = [Self.rule("npm test", "localSettings"), Self.rule("ls", "userSettings"), Self.rule("pwd", "localSettings")]
        let request = try #require(try custom(input: #"{"command":"ls"}"#,
                                              suggestions: "[\(suggestions.joined(separator: ","))]").request)
        #expect(request.reviewText == """
            ls

            “Always” allows, for this project:
            Bash(npm test)
            Bash(pwd)

            “Always” allows, for all projects:
            Bash(ls)
            """)
    }

    @Test("Rules too long to review take Always away, but the request can still be answered")
    func longRulesDropAlways() throws {
        let long = String(repeating: "x", count: ClaudePermission.maxDetailLength)
        let request = try #require(try custom(input: #"{"command":"ls"}"#, suggestions: "[\(Self.rule(long, "localSettings"))]").request)
        #expect(request.options == [.allow, .deny])
        #expect(request.always == nil)
    }

    @Test("A suggestion that denies, or that Tether can't describe, doesn't offer Always", arguments: [
        #"[{"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"deny","destination":"session"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"allow","destination":"somewhereNew"}]"#,
        #"[{"type":"addRules","rules":[{"ruleContent":"ls"}],"behavior":"allow","destination":"session"}]"#,
        #"[{"type":"addRules","rules":[],"behavior":"allow","destination":"session"}]"#,
        #"[{"type":"setMode","mode":"acceptEdits","destination":"session"}]"#,
    ])
    func unclearSuggestionsAreLeftOut(suggestions: String) throws {
        let request = try #require(try custom(input: #"{"command":"ls"}"#, suggestions: suggestions).request)
        #expect(request.options == [.allow, .deny])
    }

    // Output format: https://code.claude.com/docs/en/hooks, PermissionRequest decision control.
    @Test("Each decision becomes Claude Code's own output, and Always returns only the rule, unchanged")
    func rendersDecisions() throws {
        let asked = try custom(input: #"{"command":"ls"}"#, suggestions: """
            [{"type":"setMode","mode":"acceptEdits","destination":"session"},
             {"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"ls"}],"behavior":"allow","destination":"localSettings"}]
            """)
        func expected(_ decision: String) throws -> JSONValue {
            try json(Data(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":\#(decision)}}"#.utf8))
        }
        #expect(try json(adapter.reply(.allow, to: asked)) == expected(#"{"behavior":"allow"}"#))
        #expect(try json(adapter.reply(.deny, to: asked))
            == expected(#"{"behavior":"deny","message":"The user denied this in Tether."}"#))
        #expect(try json(adapter.reply(.allowAlways, to: asked)) == expected("""
            {"behavior":"allow","updatedPermissions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"ls"}],
            "behavior":"allow","destination":"localSettings"}]}
            """))
        #expect(adapter.reply(.allowAlways, to: try event("PermissionRequest-Bash")) == nil)
    }

    @Test("Questions and plan approvals aren't answerable, and still alert")
    func notAnswerable() throws {
        #expect(try event("PermissionRequest-AskUserQuestion").request == nil)
        let plan = try custom(tool: "ExitPlanMode", input: #"{"plan":"1. Do it"}"#)
        #expect(plan.request == nil)
        #expect(plan.kind == .attentionPermission)
    }

    @Test("Characters that could hide text are shown as escapes; ordinary ones aren't", arguments: [
        ("a\u{202E}b", #"a\u{202E}b"#),   // right-to-left override
        ("a\u{200B}b", #"a\u{200B}b"#),   // zero-width space
        ("a\u{1B}[8mb", #"a\u{1B}[8mb"#), // terminal escape
        ("a\rb", #"a\u{D}b"#),            // carriage return, which overwrites the line in a terminal
        ("a\u{A0}b", #"a\u{A0}b"#),       // looks like a space, isn't one
        ("a\u{E0041}b", #"a\u{E0041}b"#), // tag character
        ("echo 'é 日本 🎉'\n\tls", "echo 'é 日本 🎉'\n\tls"),
    ])
    func hiddenCharactersAreShown(raw: String, shown: String) {
        #expect(ClaudePermission.detail(of: ["command": .string(raw)]) == shown)
    }

    @Test("A request too long to review in the notch isn't offered")
    func tooLongToReview() throws {
        let long = String(repeating: "a", count: ClaudePermission.maxDetailLength + 1)
        #expect(try custom(input: #"{"command":"\#(long)"}"#).request == nil)
    }

    @Test("Every input field is shown, so an unusual option can't go unnoticed")
    func everyFieldIsShown() throws {
        let request = try #require(try custom(input: #"{"command":"ls","dangerouslyDisableSandbox":true,"timeout":5000}"#).request)
        #expect(request.detail == "ls\n\ndangerouslyDisableSandbox: true\n\ntimeout: 5000")
    }

    @Test("A finished tool carries the same input as its permission request")
    func finishedToolCarriesInput() throws {
        let input = JSONValue.object(["command": .string("curl -s -o /dev/null https://example.com"),
                                      "description": .string("Fetch example.com and discard the output")])
        #expect(try event("PermissionRequest-Bash-rule").toolInput == input)
        #expect(try event("PostToolUse-Bash-rule").toolInput == input)
    }
}
