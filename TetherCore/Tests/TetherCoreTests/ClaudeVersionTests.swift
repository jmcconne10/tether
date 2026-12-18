import Testing
@testable import TetherCore

@Suite struct ClaudeVersionTests {
    @Test("The version is the first X.Y.Z in claude --version output", arguments: [
        ("2.1.352 (Claude Code)\n", ClaudeVersion(2, 1, 352)),
        ("1.0.38", ClaudeVersion(1, 0, 38)),
        ("claude 10.20.30-beta.1", ClaudeVersion(10, 20, 30)),
    ])
    func parsesVersion(output: String, expected: ClaudeVersion) {
        #expect(ClaudeVersion.parse(output) == expected)
    }

    @Test("Output without a version gives nil", arguments: ["", "command not found", "2.1", "v.1.2"])
    func noVersion(output: String) {
        #expect(ClaudeVersion.parse(output) == nil)
    }

    // Expected lists come from the table in docs/research.md §4.1.
    static let all = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
                      "PermissionRequest", "Notification", "Stop", "StopFailure", "Interrupt", "SessionEnd"]

    @Test("Each version gets the events it supports, in a fixed order", arguments: [
        (ClaudeVersion(2, 1, 352), all),
        (ClaudeVersion(2, 1, 335), all),
        (ClaudeVersion(2, 1, 334), all.filter { $0 != "Interrupt" }),
        (ClaudeVersion(2, 1, 119), all.filter { $0 != "Interrupt" }),
        (ClaudeVersion(2, 1, 118), all.filter { !["Interrupt", "PostToolUseFailure"].contains($0) }),
        (ClaudeVersion(2, 1, 77), all.filter { !["Interrupt", "PostToolUseFailure", "StopFailure"].contains($0) }),
        (ClaudeVersion(2, 0, 44), ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Notification",
                                   "Stop", "SessionEnd"]),
        (ClaudeVersion(1, 0, 38), ["PreToolUse", "PostToolUse", "Notification", "Stop"]),
        (ClaudeVersion(1, 0, 37), []),
    ])
    func eventsForVersion(version: ClaudeVersion, expected: [String]) {
        #expect(ClaudeHookEvents.events(for: version) == expected)
    }

    @Test("An unknown version gets the events that predate 2.1")
    func unknownVersion() {
        #expect(ClaudeHookEvents.events(for: nil) == ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
                                                      "PermissionRequest", "Notification", "Stop", "SessionEnd"])
    }
}
