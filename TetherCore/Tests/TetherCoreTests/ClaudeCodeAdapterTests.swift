import Foundation
import Testing
@testable import TetherCore

// Expected values follow the Claude Code mapping table in docs/protocol.md §4, applied by hand to the
// recorded fixtures in Fixtures/claude-code/.
@Suite struct ClaudeCodeAdapterTests {
    let adapter = ClaudeCodeAdapter()
    let eventID = UUID(uuidString: "00000000-0000-4000-8000-0000000000ee")!
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let sessionID = "00000000-0000-4000-8000-000000000001"

    func normalize(_ fixture: String, host: HostInfo? = nil) throws -> TetherEvent? {
        adapter.normalize(try Fixture.envelope("claude-code", fixture, host: host), id: eventID, now: now)
    }

    @Test("SessionStart becomes session.started with the session's details, host and raw payload")
    func sessionStart() throws {
        let host = HostInfo(hookPID: 300, processChain: [ProcessChainEntry(pid: 100, name: "claude")])

        let event = try normalize("SessionStart", host: host)

        #expect(event == TetherEvent(
            id: eventID,
            time: Date(timeIntervalSince1970: 1_797_538_743),
            agent: "claude-code",
            session: .init(id: Self.sessionID, cwd: "/Users/dev/projects/demo",
                           transcriptPath: "/Users/dev/.claude/projects/-Users-dev-projects-demo/\(Self.sessionID).jsonl"),
            kind: .sessionStarted,
            host: host,
            raw: try Fixture.payload("claude-code", "SessionStart")
        ))
    }

    // One row per fixture: the docs/protocol.md §4 Claude table, by hand.
    @Test("Each Claude hook maps to its event kind, or is ignored", arguments: [
        ("SessionStart", TetherEvent.Kind?.some(.sessionStarted)),
        ("UserPromptSubmit", .turnStarted),
        ("PreToolUse-Bash", .toolStarted),
        ("PreToolUse-Bash-in-subagent", .toolStarted),
        ("PostToolUse-Bash", .toolFinished),
        ("PostToolUseFailure-Bash", .toolFinished),
        ("PermissionRequest-Bash", .attentionPermission),
        ("Notification-permission_prompt", .attentionPermission),
        ("Notification-idle_prompt", .attentionInput),
        ("Stop", .turnFinished),
        ("StopFailure", .turnFailed),
        ("Interrupt", .turnInterrupted),
        ("SessionEnd-prompt_input_exit", .sessionEnded),
        ("SubagentStart", nil),
        ("SubagentStop", nil),
        ("SubagentStop-internal", nil),
    ])
    func kindPerHook(fixture: String, expected: TetherEvent.Kind?) throws {
        #expect(try normalize(fixture)?.kind == expected)
    }

    @Test("Tool events carry the tool's name, id and any error", arguments: [
        ("PreToolUse-Bash", TetherEvent.Tool(name: "Bash", id: "toolu_000000000000000000000001")),
        ("PostToolUse-Bash", TetherEvent.Tool(name: "Bash", id: "toolu_000000000000000000000001")),
        ("PostToolUseFailure-Bash", TetherEvent.Tool(name: "Bash", id: "toolu_000000000000000000000002",
                                                     error: "Exit code 1\ncat: does-not-exist.txt: No such file or directory")),
        // PermissionRequest has no tool_use_id (CLAUDE.md, agent facts).
        ("PermissionRequest-Bash", TetherEvent.Tool(name: "Bash")),
    ])
    func toolDetails(fixture: String, expected: TetherEvent.Tool) throws {
        #expect(try normalize(fixture)?.tool == expected)
    }

    @Test("Attention events carry the reason, message and reported confidence", arguments: [
        ("PermissionRequest-Bash", TetherEvent.Attention(reason: .permission, confidence: .reported)),
        ("Notification-permission_prompt",
         TetherEvent.Attention(reason: .permission, message: "Claude needs your permission", confidence: .reported)),
        ("Notification-idle_prompt",
         TetherEvent.Attention(reason: .idle, message: "Claude is waiting for your input", confidence: .reported)),
    ])
    func attentionDetails(fixture: String, expected: TetherEvent.Attention) throws {
        #expect(try normalize(fixture)?.attention == expected)
    }

    // No recordings of these yet; payload shape from https://code.claude.com/docs/en/hooks (Notification).
    @Test("Other attention notifications map to their reasons", arguments: [
        ("agent_needs_input", TetherEvent.Attention.Reason.question),
        ("elicitation_dialog", .elicitation),
        ("elicitation_url_dialog", .elicitation),
    ])
    func otherNotificationReasons(type: String, expected: TetherEvent.Attention.Reason) {
        let envelope = Envelope(agent: "claude-code", payload: .object([
            "session_id": .string("s1"), "hook_event_name": .string("Notification"),
            "notification_type": .string(type), "message": .string("Example"),
        ]))

        let event = adapter.normalize(envelope, id: eventID, now: now)

        #expect(event?.kind == .attentionInput)
        #expect(event?.attention?.reason == expected)
    }

    @Test("Turn and session endings carry Claude's reason or error", arguments: [
        ("Stop", TetherEvent.Outcome?.none),  // background_tasks is empty
        ("StopFailure", .init(reason: "rate_limit", error: "429 Too Many Requests")),
        ("Interrupt", .init(reason: "stop")),
        ("SessionEnd-prompt_input_exit", .init(reason: "prompt_input_exit")),
    ])
    func outcomeDetails(fixture: String, expected: TetherEvent.Outcome?) throws {
        #expect(try normalize(fixture)?.outcome == expected)
    }

    @Test("Stop with background tasks still running is marked background_work")
    func stopWithBackgroundTasks() throws {
        guard case .object(var fields) = try Fixture.payload("claude-code", "Stop") else {
            Issue.record("fixture isn't an object"); return
        }
        fields["background_tasks"] = .array([.object(["id": .string("task-1")])])

        let event = adapter.normalize(Envelope(agent: "claude-code", payload: .object(fields)), id: eventID, now: now)

        #expect(event?.outcome == .init(backgroundWork: true))
    }

    @Test("Events from inside a subagent keep the parent session and carry the subagent id")
    func subagentEventKeepsParentSession() throws {
        let event = try normalize("PreToolUse-Bash-in-subagent")

        // The parent's session_id in the headless recording this fixture came from (not Self.sessionID).
        #expect(event?.session.id == "00000000-0000-4000-8000-000000000007")
        #expect(event?.session.subagentID == "a0000000000000002")
    }

    @Test("A payload without session_id is ignored")
    func missingSessionIDIgnored() {
        let envelope = Envelope(agent: "claude-code", payload: .object(["hook_event_name": .string("Stop")]))

        #expect(adapter.normalize(envelope, id: eventID, now: now) == nil)
    }

    @Test("Without an envelope time (bare payload), the event uses the current time")
    func barePayloadUsesNow() throws {
        let envelope = try Fixture.envelope("claude-code", "Stop", receivedAt: nil)

        #expect(adapter.normalize(envelope, id: eventID, now: now)?.time == now)
    }

    // Recorded 2026-12-17: Claude Code shows AskUserQuestion through its permission flow (PreToolUse, then
    // PermissionRequest, then a generic permission_prompt notification), but the user is being asked a question.
    @Test("AskUserQuestion means the session needs an answer, not permission", arguments: [
        "PreToolUse-AskUserQuestion", "PermissionRequest-AskUserQuestion",
    ])
    func askUserQuestionNeedsInput(fixture: String) throws {
        let event = try normalize(fixture)

        #expect(event?.kind == .attentionInput)
        #expect(event?.attention == .init(reason: .question, confidence: .reported))
        #expect(event?.tool?.name == "AskUserQuestion")
    }

    // Headless detection: `claude -p` / `--print` runs (CLAUDE.md decision 2: never alert for them).
    @Test("A run with -p or --print is not interactive; other runs leave the default", arguments: [
        ([ProcessChainEntry(pid: 200, name: "sh", flags: ["-c"]), ProcessChainEntry(pid: 100, name: "claude", flags: ["-p"])], Bool?.some(false)),
        ([ProcessChainEntry(pid: 100, name: "claude", flags: ["--print", "--model"])], false),
        ([ProcessChainEntry(pid: 100, name: "claude", flags: ["--permission-mode"])], nil),
        ([ProcessChainEntry(pid: 100, name: "claude")], nil),
        // Only the agent's own flags count, not those of the shell that launched it.
        ([ProcessChainEntry(pid: 100, name: "claude"), ProcessChainEntry(pid: 50, name: "python3", flags: ["-p"])], nil),
    ])
    func headlessRuns(chain: [ProcessChainEntry], expected: Bool?) throws {
        let event = try normalize("UserPromptSubmit", host: HostInfo(hookPID: 300, processChain: chain))
        #expect(event?.session.interactive == expected)
    }

    @Test("The project folder from the hook's environment becomes the workspace path")
    func projectFolder() throws {
        let event = try normalize("Stop", host: HostInfo(env: ["CLAUDE_PROJECT_DIR": "/w/demo"]))
        #expect(event?.session.workspacePaths == ["/w/demo"])
        #expect(try normalize("Stop")?.session.workspacePaths == nil)
    }

    // Task shapes captured from Claude Code on 2026-12-19 (docs/protocol.md §4).
    @Test("A background command doesn't hold back the finish, because a server may never end; other work does", arguments: [
        (["shell"], false), (["shell", "shell"], false), (["subagent"], true), (["shell", "subagent"], true),
        (["something_new"], true),
    ])
    func backgroundTaskTypes(types: [String], background: Bool) throws {
        var envelope = try Fixture.envelope("claude-code", "Stop")
        guard case .object(var fields) = envelope.payload else { Issue.record("not an object"); return }
        fields["background_tasks"] = .array(types.map {
            .object(["id": .string("bt000000"), "type": .string($0), "status": .string("running"),
                     "description": .string("Background work")])
        })
        envelope.payload = .object(fields)

        let event = try #require(adapter.normalize(envelope, id: eventID, now: now))
        #expect(event.kind == .turnFinished)
        #expect((event.outcome?.backgroundWork == true) == background)
        #expect(Session(first: event).state == (background ? .working : .finished(error: nil)))
    }
}
