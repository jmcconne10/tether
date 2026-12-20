import Foundation

/// Claude Code hook payloads → TetherEvents, per the mapping table in docs/protocol.md §4.
/// Payload fields: https://code.claude.com/docs/en/hooks (common fields plus per-event ones, snake_case).
public struct ClaudeCodeAdapter: AgentAdapter {
    public let agent = "claude-code"

    public init() {}

    private static let askUserQuestion = "AskUserQuestion"

    public func normalize(_ envelope: Envelope, id: UUID, now: Date) -> TetherEvent? {
        guard case .object(let fields) = envelope.payload,
              let sessionID = fields["session_id"]?.stringValue,
              let hookName = fields["hook_event_name"]?.stringValue
        else { return nil }

        let kind: TetherEvent.Kind
        var attention: TetherEvent.Attention?
        var outcome: TetherEvent.Outcome?
        var request: TetherEvent.Request?
        switch hookName {
        case "PreToolUse" where fields["tool_name"]?.stringValue == Self.askUserQuestion,
             "PermissionRequest" where fields["tool_name"]?.stringValue == Self.askUserQuestion:
            // Claude Code runs AskUserQuestion through its permission flow, but the user is being asked a
            // question, not for permission (recorded 2026-12-17, docs/protocol.md §4).
            kind = .attentionInput
            attention = .init(reason: .question, confidence: .reported)
        case "SessionStart": kind = .sessionStarted
        case "UserPromptSubmit": kind = .turnStarted
        case "PreToolUse": kind = .toolStarted
        case "PostToolUse", "PostToolUseFailure": kind = .toolFinished
        case "PermissionRequest":
            request = ClaudePermission.request(id: id, fields: fields)
            kind = .attentionPermission
            attention = .init(reason: .permission, confidence: .reported)
        case "Notification":
            guard let (notificationKind, reason) = Self.mapNotification(fields["notification_type"]?.stringValue)
            else { return nil }
            kind = notificationKind
            attention = .init(reason: reason, message: fields["message"]?.stringValue, confidence: .reported)
        case "Stop":
            kind = .turnFinished
            // A subagent still running: the turn is done but the work isn't, so don't alert yet. A background command
            // (type "shell") doesn't count: it's often a server or watcher that never ends, which would hide the finish
            // for good (seen 2026-12-19). A task of an unknown type counts as work.
            if case .array(let tasks) = fields["background_tasks"], tasks.contains(where: { !Self.isShell($0) }) {
                outcome = .init(backgroundWork: true)
            }
        case "StopFailure":
            kind = .turnFailed
            outcome = .init(reason: fields["error"]?.stringValue, error: fields["error_details"]?.stringValue)
        case "Interrupt":
            kind = .turnInterrupted
            outcome = .init(reason: fields["reason"]?.stringValue)
        case "SessionEnd":
            kind = .sessionEnded
            outcome = .init(reason: fields["reason"]?.stringValue)
        default:
            // Includes SubagentStart/SubagentStop: Claude Code sends an internal SubagentStop about a second
            // after every Stop, which would wipe the "finished" alert. Real subagents run inside the parent's
            // Agent tool, whose Pre/PostToolUse already cover them (docs/protocol.md §4).
            return nil
        }

        var tool: TetherEvent.Tool?
        var toolInput: JSONValue?
        if ["PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest"].contains(hookName) {
            tool = .init(name: fields["tool_name"]?.stringValue,
                         id: fields["tool_use_id"]?.stringValue,  // absent on PermissionRequest
                         error: fields["error"]?.stringValue)      // only on PostToolUseFailure
        }

        if ["PermissionRequest", "PostToolUse", "PostToolUseFailure"].contains(hookName) { toolInput = fields["tool_input"] }

        return TetherEvent(
            id: id,
            time: envelope.receivedAt ?? now,
            agent: agent,
            session: .init(id: sessionID,
                           subagentID: fields["agent_id"]?.stringValue,
                           cwd: fields["cwd"]?.stringValue,
                           workspacePaths: envelope.host?.env?["CLAUDE_PROJECT_DIR"].map { [$0] },
                           transcriptPath: fields["transcript_path"]?.stringValue,
                           interactive: Self.isHeadless(envelope.host) ? false : nil),
            kind: kind,
            tool: tool,
            attention: attention,
            outcome: outcome,
            request: request,
            toolInput: toolInput,
            host: envelope.host,
            raw: envelope.payload
        )
    }

    public func reply(_ decision: PermissionDecision, to event: TetherEvent) -> Data? {
        guard case .object(let fields) = event.raw else { return nil }
        return ClaudePermission.reply(decision, fields: fields)
    }

    private static func isShell(_ task: JSONValue) -> Bool {
        if case .object(let fields) = task { fields["type"]?.stringValue == "shell" } else { false }
    }

    /// `claude -p` / `claude --print` runs once and exits; nobody is watching it, so it must never alert
    /// (CLAUDE.md decision 2). The helper reports the agent process's option names (docs/protocol.md §1).
    private static func isHeadless(_ host: HostInfo?) -> Bool {
        guard let flags = host?.agentProcess?.flags else { return false }
        return flags.contains("-p") || flags.contains("--print")
    }

    /// Notification types from https://code.claude.com/docs/en/hooks. Ones that don't need the user
    /// (auth_success, agent_completed, quota_*, …) are ignored.
    private static func mapNotification(_ type: String?) -> (TetherEvent.Kind, TetherEvent.Attention.Reason)? {
        switch type {
        case "permission_prompt": (.attentionPermission, .permission)
        case "idle_prompt": (.attentionInput, .idle)
        case "agent_needs_input": (.attentionInput, .question)
        case "elicitation_dialog", "elicitation_url_dialog": (.attentionInput, .elicitation)
        default: nil
        }
    }
}
