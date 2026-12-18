import Foundation
import Testing
@testable import TetherCore

// Expected values follow the Antigravity mapping table in docs/protocol.md §4 and the M4 findings in
// docs/research.md §4.2, applied by hand to the scrubbed fixtures in Fixtures/antigravity/.
@Suite struct AntigravityAdapterTests {
    let adapter = AntigravityAdapter()
    let eventID = UUID(uuidString: "00000000-0000-4000-8000-0000000000ee")!
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func normalize(_ fixture: String, host: HostInfo? = nil) throws -> TetherEvent? {
        adapter.normalize(try Fixture.envelope("antigravity", fixture, host: host), id: eventID, now: now)
    }

    @Test("Each Antigravity hook maps to its event kind, or is ignored", arguments: [
        ("SessionStart", TetherEvent.Kind?.some(.sessionStarted)),
        ("SessionStart-subagent", .sessionStarted),
        ("PreInvocation", .turnStarted),          // invocationNum 0: first model call of a turn
        ("PostInvocation", nil),
        ("PreToolUse-read_file", .toolStarted),
        ("PreToolUse-run_command-sleep15", .toolStarted),
        ("PreToolUse-invoke_subagent", .toolStarted),
        ("PreToolUse-send_message-in-subagent", .toolStarted),
        ("PreToolUse-ask_question", .attentionInput),
        ("PostToolUse-read_file", .toolFinished),
        ("PostToolUse-ask_question", .toolFinished),
        ("PostToolUse-run_command-sandbox_error", .toolFinished),
        ("Stop", .turnFinished),
        ("Stop-not_fullyIdle", .turnFinished),
        ("Stop-subagent", .turnFinished),
    ])
    func kindMapping(fixture: String, expected: TetherEvent.Kind?) throws {
        #expect(try normalize(fixture)?.kind == expected)
    }

    static let root = "00000000-0000-4000-8000-000000000001"
    static let child = "00000000-0000-4000-8000-000000000003"

    @Test("SessionStart carries the conversation's folder, workspaces, transcript, host and raw payload")
    func sessionDetails() throws {
        let host = HostInfo(hookPID: 300, processChain: [ProcessChainEntry(pid: 100, name: "agy")])
        let event = try normalize("SessionStart", host: host)
        #expect(event == TetherEvent(
            id: eventID, time: Date(timeIntervalSince1970: 1_797_538_743), agent: "antigravity", product: "antigravity-cli",
            session: .init(id: Self.root, cwd: "/Users/dev/projects/demo", workspacePaths: ["/Users/dev/projects/demo"],
                           transcriptPath: "/Users/dev/.gemini/antigravity-cli/brain/\(Self.root)/.system_generated/logs/transcript_full.jsonl"),
            kind: .sessionStarted, host: host, raw: try Fixture.payload("antigravity", "SessionStart")))
    }

    @Test("A subagent's conversation names its root as parent; a root has no parent", arguments: [
        ("SessionStart-subagent", Self.child, String?.some(Self.root)),
        ("Stop-subagent", Self.child, Self.root),
        ("SessionStart", Self.root, nil),
    ])
    func parentLink(fixture: String, id: String, parent: String?) throws {
        let session = try #require(try normalize(fixture)).session
        #expect(session.id == id)
        #expect(session.parentID == parent)
    }

    @Test("Tool events carry the tool's name, id and a non-empty error; ask_question is a reported question", arguments: [
        ("PostToolUse-read_file", TetherEvent.Tool(name: "read_file", id: "call_0000000000000000003")),
        ("PostToolUse-run_command-sandbox_error", .init(name: "run_command", id: "call_0000000000000000005")),
        ("PostToolUse-ask_question", .init(name: "ask_question", id: "call_0000000000000000001")),
    ])
    func toolFields(fixture: String, expected: TetherEvent.Tool) throws {
        #expect(try normalize(fixture)?.tool == expected)
    }

    @Test("A PostToolUse with an error string reports it")
    func toolError() throws {
        var envelope = try Fixture.envelope("antigravity", "PostToolUse-read_file")
        guard case .object(var fields) = envelope.payload else { return }
        fields["error"] = .string("permission denied")
        envelope.payload = .object(fields)
        #expect(adapter.normalize(envelope, id: eventID, now: now)?.tool?.error == "permission denied")
    }

    @Test("ask_question becomes a reported question with the tool attached")
    func askQuestion() throws {
        let event = try #require(try normalize("PreToolUse-ask_question"))
        #expect(event.attention == .init(reason: .question, confidence: .reported))
        #expect(event.tool == .init(name: "ask_question", id: "call_0000000000000000001"))
    }
}

// ADR 0003 "Threshold": WaitMsBeforeAsync + 1 s, or 10 s + 1 s when the arg is missing or not a number.
extension AntigravityAdapterTests {
    @Test("A started tool asks for an approval guess after WaitMsBeforeAsync + 1 s, else after 11 s", arguments: [
        ("PreToolUse-run_command-sleep15", 11_000),          // WaitMsBeforeAsync 10000
        ("PreToolUse-run_command-BypassSandbox", 6_000),     // WaitMsBeforeAsync 5000
        ("PreToolUse-read_file", 11_000),                    // no arg
        ("PreToolUse-invoke_subagent", 11_000),
    ])
    func approvalHint(fixture: String, expectedMs: Int) throws {
        #expect(try normalize(fixture)?.tool?.inferApprovalAfterMs == expectedMs)
    }

    @Test("A WaitMsBeforeAsync that isn't a usable number falls back to 11 s", arguments: [
        JSONValue.string("5000"), .number(-1), .number(1e12), .null,
    ])
    func approvalHintFallback(value: JSONValue) throws {
        var envelope = try Fixture.envelope("antigravity", "PreToolUse-run_command-sleep15")
        guard case .object(var fields) = envelope.payload, case .object(var call) = fields["toolCall"],
              case .object(var args) = call["args"] else { Issue.record("fixture shape"); return }
        args["WaitMsBeforeAsync"] = value
        call["args"] = .object(args)
        fields["toolCall"] = .object(call)
        envelope.payload = .object(fields)
        #expect(adapter.normalize(envelope, id: eventID, now: now)?.tool?.inferApprovalAfterMs == 11_000)
    }

    @Test("Only tool.started gets the hint: not ask_question, not PostToolUse", arguments: [
        "PreToolUse-ask_question", "PostToolUse-run_command-sleep15",
    ])
    func noHintElsewhere(fixture: String) throws {
        #expect(try normalize(fixture)?.tool?.inferApprovalAfterMs == nil)
    }
}

// docs/protocol.md §4 Stop rows. USER_CANCELED and ERROR are documented but were never observed in M4.
extension AntigravityAdapterTests {
    /// The Stop fixture with some fields replaced (nil removes the field).
    func stop(_ changes: [String: JSONValue?]) throws -> TetherEvent? {
        var envelope = try Fixture.envelope("antigravity", "Stop")
        guard case .object(var fields) = envelope.payload else { return nil }
        for (key, value) in changes { fields[key] = value }
        envelope.payload = .object(fields)
        return adapter.normalize(envelope, id: eventID, now: now)
    }

    @Test("Stop: fullyIdle true finishes; false finishes with background work; the reason is kept")
    func stopFullyIdle() throws {
        let done = try #require(try normalize("Stop"))
        #expect(done.kind == .turnFinished)
        #expect(done.outcome == .init(reason: "NO_TOOL_CALL"))

        let background = try #require(try normalize("Stop-not_fullyIdle"))
        #expect(background.kind == .turnFinished)
        #expect(background.outcome == .init(reason: "NO_TOOL_CALL", backgroundWork: true))
    }

    @Test("Stop without fullyIdle counts as finished")
    func stopMissingFullyIdle() throws {
        #expect(try stop(["fullyIdle": JSONValue?.none])?.outcome == .init(reason: "NO_TOOL_CALL"))
    }

    @Test("Stop with USER_CANCELED is an interruption")
    func stopCanceled() throws {
        let event = try #require(try stop(["terminationReason": .string("USER_CANCELED")]))
        #expect(event.kind == .turnInterrupted)
        #expect(event.outcome == .init(reason: "USER_CANCELED"))
    }

    @Test("Stop with ERROR fails the turn with the error text when there is one", arguments: [
        ("model overloaded", TetherEvent.Outcome(reason: "ERROR", error: "model overloaded")),
        ("", TetherEvent.Outcome(reason: "ERROR")),
    ])
    func stopError(error: String, expected: TetherEvent.Outcome) throws {
        let event = try #require(try stop(["terminationReason": .string("ERROR"), "error": .string(error)]))
        #expect(event.kind == .turnFailed)
        #expect(event.outcome == expected)
    }
}

// Process chains as seen in M4 (research §4.2 "Product detection", "Headless"): nearest ancestor first, starting
// with the `sh` Antigravity runs each hook through.
extension AntigravityAdapterTests {
    static func chain(_ names: [String], agentFlags: [String]? = nil) -> HostInfo {
        HostInfo(hookPID: 900, processChain: names.enumerated().map { index, name in
            ProcessChainEntry(pid: Int32(800 - index), name: name, flags: index == 1 ? agentFlags : nil)
        })
    }

    @Test("The product comes from the process chain", arguments: [
        (["sh", "language_server", "Antigravity", "launchd"], String?.some("antigravity-app")),
        (["sh", "agy", "Antigravity IDE Helper (Plugin)", "Electron"], "antigravity-ide"),
        (["sh", "agy", "zsh", "Terminal"], "antigravity-cli"),
        (["sh", "agy"], "antigravity-cli"),
        (["sh", "something_else", "Antigravity"], nil),
        ([], nil),
    ])
    func product(names: [String], expected: String?) throws {
        #expect(try normalize("PreInvocation", host: Self.chain(names))?.product == expected)
    }

    @Test("No host means no product")
    func noHostNoProduct() throws {
        #expect(try normalize("PreInvocation")?.product == nil)
    }

    @Test("agy with -p, --print or --prompt is headless; other flags aren't", arguments: [
        (["-p"], Bool?.some(false)), (["--print"], false), (["--prompt"], false), (["-c"], nil), ([], nil),
    ])
    func headless(flags: [String], expected: Bool?) throws {
        let host = Self.chain(["sh", "agy", "zsh"], agentFlags: flags)
        #expect(try normalize("Stop", host: host)?.session.interactive == expected)
    }

    @Test("Without hookEventName (App before 2.38), the envelope's hook_event names the event")
    func hookEventFallback() throws {
        var envelope = try Fixture.envelope("antigravity", "PreInvocation")
        guard case .object(var fields) = envelope.payload else { return }
        fields["hookEventName"] = nil
        envelope.payload = .object(fields)
        #expect(adapter.normalize(envelope, id: eventID, now: now) == nil)

        envelope.hookEvent = "PreInvocation"
        #expect(adapter.normalize(envelope, id: eventID, now: now)?.kind == .turnStarted)
    }

    @Test("The payload's hookEventName wins over hook_event")
    func payloadNameWins() throws {
        var envelope = try Fixture.envelope("antigravity", "Stop")
        envelope.hookEvent = "PreInvocation"
        #expect(adapter.normalize(envelope, id: eventID, now: now)?.kind == .turnFinished)
    }

    @Test("A payload without conversationId is dropped")
    func missingConversation() throws {
        let envelope = Envelope(agent: "antigravity", payload: .object(["hookEventName": .string("Stop")]))
        #expect(adapter.normalize(envelope, id: eventID, now: now) == nil)
    }
}

extension AntigravityAdapterTests {
    // M4 recordings: a command that goes async sends PostInvocation + PreInvocation (next model call) at
    // WaitMsBeforeAsync, but Stop 1.7-3.5 s later, after the approval guess would fire. So every model call has to
    // count as activity (docs/antigravity-decisions.md B1, C2).
    @Test("Every PreInvocation means the agent is working, not just the first of a turn", arguments: [0.0, 1, 2])
    func everyPreInvocationIsWork(invocation: Double) throws {
        var envelope = try Fixture.envelope("antigravity", "PreInvocation")
        guard case .object(var fields) = envelope.payload else { return }
        fields["invocationNum"] = .number(invocation)
        envelope.payload = .object(fields)
        #expect(adapter.normalize(envelope, id: eventID, now: now)?.kind == .turnStarted)
    }
}
