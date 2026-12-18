import Foundation

/// Antigravity hook payloads → TetherEvents, per the mapping table in docs/protocol.md §4 (validated in M4).
/// Payload fields are camelCase. Why each rule exists, and how to re-check it after an Antigravity update:
/// docs/antigravity-decisions.md.
public struct AntigravityAdapter: AgentAdapter {
    public let agent = "antigravity"

    public init() {}

    private static let askQuestion = "ask_question"

    /// No hook fires while Antigravity waits for approval, so the app guesses after this much silence (ADR 0003):
    /// a command that runs without a prompt either ends or goes async (sending Stop) by `WaitMsBeforeAsync`, so silence
    /// 1 s past it means a prompt. The arg is undocumented and tool-specific: a missing or implausible value (outside
    /// 0-10 min) uses the 10 s default seen in M4.
    static func approvalGuessDelayMs(_ call: [String: JSONValue]?) -> Int {
        let margin = 1000, fallback = 10_000
        guard case .object(let args) = call?["args"], case .number(let wait) = args["WaitMsBeforeAsync"],
              (0...600_000).contains(wait) else { return fallback + margin }
        return Int(wait) + margin
    }

    public func normalize(_ envelope: Envelope, id: UUID, now: Date) -> TetherEvent? {
        guard case .object(let fields) = envelope.payload,
              let conversationID = fields["conversationId"]?.stringValue,
              // App versions before 2.38 send no hookEventName, so the hook command passes it (--event).
              let hookName = fields["hookEventName"]?.stringValue ?? envelope.hookEvent
        else { return nil }

        let call: [String: JSONValue]? = if case .object(let call) = fields["toolCall"] { call } else { nil }
        let toolName = call?["name"]?.stringValue

        let kind: TetherEvent.Kind
        var attention: TetherEvent.Attention?
        var outcome: TetherEvent.Outcome?
        switch hookName {
        case "SessionStart": kind = .sessionStarted
        case "PreInvocation":
            // Every model call sends one (invocationNum 0 is the first of a turn). All count as work: when a command goes
            // async the next call's PreInvocation is the first event (Stop comes 1.7-3.5 s later), and it must cancel
            // the approval guess (M4 recordings; docs/antigravity-decisions.md B1, C2).
            kind = .turnStarted
        case "PreToolUse" where toolName == Self.askQuestion:
            kind = .attentionInput
            attention = .init(reason: .question, confidence: .reported)
        case "PreToolUse": kind = .toolStarted
        case "PostToolUse": kind = .toolFinished
        case "Stop":
            let reason = fields["terminationReason"]?.stringValue
            let error = fields["error"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
            switch reason {
            // Documented but never observed in M4: cancelling sends no hook at all (docs/antigravity-decisions.md B5).
            case "USER_CANCELED": kind = .turnInterrupted
            case "ERROR": kind = .turnFailed
            default: kind = .turnFinished
            }
            // fullyIdle false: an async command or a subagent is still running, and a later Stop with fullyIdle true
            // follows. A missing value counts as idle.
            let background = kind == .turnFinished && fields["fullyIdle"] == .bool(false)
            outcome = .init(reason: reason, error: error, backgroundWork: background ? true : nil)
        default:
            // PostInvocation (always followed by a PreInvocation or Stop within ~30 ms), and anything newer.
            return nil
        }

        var tool: TetherEvent.Tool?
        if hookName == "PreToolUse" || hookName == "PostToolUse" {
            let error = fields["error"]?.stringValue  // PostToolUse sends "" on success
            tool = .init(name: toolName, id: call?["id"]?.stringValue, error: error?.isEmpty == false ? error : nil)
            if kind == .toolStarted { tool?.inferApprovalAfterMs = Self.approvalGuessDelayMs(call) }
        }

        let root = fields["rootConversationId"]?.stringValue
        let workspaces: [String]? = if case .array(let paths) = fields["workspacePaths"] {
            paths.compactMap(\.stringValue)
        } else { nil }

        return TetherEvent(
            id: id, time: envelope.receivedAt ?? now, agent: agent, product: Self.product(envelope.host),
            session: .init(id: conversationID,
                           parentID: root == conversationID ? nil : root,
                           cwd: fields["cwd"]?.stringValue,
                           workspacePaths: workspaces,
                           transcriptPath: fields["transcriptPath"]?.stringValue,
                           interactive: Self.isHeadless(envelope.host) ? false : nil),
            kind: kind, tool: tool, attention: attention, outcome: outcome, host: envelope.host, raw: envelope.payload)
    }

    /// Which Antigravity product ran the hook, from the agent process and its parent (docs/antigravity-decisions.md
    /// E1). `transcriptPath` can't tell the App from the IDE: both use ~/.gemini/antigravity/.
    static func product(_ host: HostInfo?) -> String? {
        guard let chain = host?.processChain, let agent = host?.agentProcess,
              let index = chain.firstIndex(of: agent) else { return nil }
        let parent = chain.indices.contains(index + 1) ? chain[index + 1].name : nil
        switch (agent.name, parent) {
        case ("language_server", "Antigravity"): return "antigravity-app"
        case ("agy", "Antigravity IDE Helper (Plugin)"): return "antigravity-ide"
        case ("agy", _): return "antigravity-cli"
        default: return nil
        }
    }

    /// `agy -p` runs once with nobody watching, so it must never alert (CLAUDE.md decision 2; decisions register E2).
    private static func isHeadless(_ host: HostInfo?) -> Bool {
        guard let flags = host?.agentProcess?.flags else { return false }
        return flags.contains { ["-p", "--print", "--prompt"].contains($0) }
    }
}
