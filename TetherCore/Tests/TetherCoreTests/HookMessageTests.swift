import Foundation
import Testing
@testable import TetherCore

// Payload shapes follow the Claude Code hooks reference (https://code.claude.com/docs/en/hooks):
// common fields plus event-specific ones. Values are made up; no real prompts or paths.
@Suite struct HookMessageTests {
    @Test("Reads the event name from a UserPromptSubmit payload and ignores the other fields")
    func readsEventNameIgnoringExtraFields() throws {
        let json = Data("""
        {
          "session_id": "abc123",
          "transcript_path": "/Users/test/.claude/projects/demo/abc123.jsonl",
          "cwd": "/Users/test/demo",
          "permission_mode": "default",
          "hook_event_name": "UserPromptSubmit",
          "prompt": "example prompt"
        }
        """.utf8)

        let message = try HookMessage(json: json)

        #expect(message.hookEventName == "UserPromptSubmit")
    }

    @Test("A payload without hook_event_name throws")
    func missingEventNameThrows() {
        let json = Data(#"{"session_id": "abc123", "cwd": "/Users/test/demo"}"#.utf8)

        #expect(throws: DecodingError.self) { try HookMessage(json: json) }
    }

    @Test("Bytes that are not JSON throw")
    func invalidJSONThrows() {
        let notJSON = Data("hello from nc".utf8)

        #expect(throws: DecodingError.self) { try HookMessage(json: notJSON) }
    }
}
