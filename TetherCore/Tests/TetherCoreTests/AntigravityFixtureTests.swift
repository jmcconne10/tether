import Foundation
import Testing
@testable import TetherCore

/// Guards the Antigravity fixtures recorded in the M4 spike (App 2.41.3, IDE 2.10.0 via its bundled agy, CLI 1.6.0;
/// scrubbed). The AntigravityAdapter tests in M5 build on them. docs/protocol.md §4 describes what they show.
@Suite struct AntigravityFixtureTests {
    static let names = [
        "SessionStart", "SessionStart-subagent", "PreInvocation", "PostInvocation",
        "PreToolUse-read_file", "PostToolUse-read_file", "PostToolUse-run_command-sandbox_error",
        "PreToolUse-run_command-BypassSandbox", "PostToolUse-run_command-BypassSandbox",
        "PreToolUse-run_command-sleep15", "PostToolUse-run_command-sleep15",
        "PreToolUse-ask_question", "PostToolUse-ask_question",
        "PreToolUse-invoke_subagent", "PostToolUse-invoke_subagent", "PreToolUse-send_message-in-subagent",
        "Stop", "Stop-not_fullyIdle", "Stop-subagent",
    ]

    @Test("Each fixture is a payload whose hookEventName matches its file name and has the common fields",
          arguments: names)
    func fixtureShape(name: String) throws {
        guard case .object(let payload) = try Fixture.payload("antigravity", name) else {
            Issue.record("not a JSON object"); return
        }
        #expect(payload["hookEventName"]?.stringValue == String(name.split(separator: "-")[0]))
        for key in ["conversationId", "rootConversationId", "cwd", "transcriptPath", "workspacePaths"] {
            #expect(payload[key] != nil, "missing \(key)")
        }
    }

    @Test("A subagent's conversation points at its parent through rootConversationId",
          arguments: ["SessionStart-subagent", "Stop-subagent", "PreToolUse-send_message-in-subagent"])
    func subagentRoot(name: String) throws {
        guard case .object(let payload) = try Fixture.payload("antigravity", name) else { return }
        #expect(payload["conversationId"] != payload["rootConversationId"])
    }
}
