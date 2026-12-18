import Foundation
import Testing
@testable import TetherCore

// Envelope shape: docs/protocol.md §1, as sent by scripts/dev-hook.sh.
@Suite struct EnvelopeTests {
    @Test("Decodes an envelope with host info and a native payload")
    func decodesEnvelope() throws {
        let json = Data("""
        {"v":1,"agent":"claude-code","received_at":"2026-12-17T20:19:03Z",
         "host":{"hook_pid":300,"process_chain":[{"pid":200,"name":"zsh"},{"pid":100,"name":"claude"}]},
         "payload":{"hook_event_name":"Stop","session_id":"s1"}}
        """.utf8)

        let envelope = try Envelope.decode(json)

        #expect(envelope.agent == "claude-code")
        #expect(envelope.payloadFormat == .native)
        #expect(envelope.receivedAt == Date(timeIntervalSince1970: 1_797_538_743))
        #expect(envelope.host?.hookPID == 300)
        #expect(envelope.host?.processChain == [
            ProcessChainEntry(pid: 200, name: "zsh"),
            ProcessChainEntry(pid: 100, name: "claude"),
        ])
        #expect(envelope.payload == .object(["hook_event_name": .string("Stop"), "session_id": .string("s1")]))
    }

    @Test("A bare Claude payload (no envelope) is treated as claude-code with no host")
    func barePayloadIsClaudeCode() throws {
        let json = Data(#"{"hook_event_name":"Stop","session_id":"s1"}"#.utf8)

        let envelope = try Envelope.decode(json)

        #expect(envelope.agent == "claude-code")
        #expect(envelope.payloadFormat == .native)
        #expect(envelope.receivedAt == nil)
        #expect(envelope.host == nil)
        #expect(envelope.payload == .object(["hook_event_name": .string("Stop"), "session_id": .string("s1")]))
    }

    @Test("Rejects input that isn't a usable v1 envelope or bare payload", arguments: [
        "hello from nc",
        #"["not", "an", "object"]"#,
        #"{"v":2,"agent":"claude-code","received_at":"2026-12-17T20:19:03Z","payload":{}}"#,
        #"{"v":1,"agent":"claude-code","received_at":"2026-12-17T20:19:03Z","payload":"Stop"}"#,
    ])
    func rejectsUnusableInput(text: String) {
        #expect(throws: (any Error).self) { try Envelope.decode(Data(text.utf8)) }
    }

    // Rule (docs/protocol.md §1): the agent PID is the first ancestor whose name isn't a shell.
    @Test("Picks the agent PID as the first non-shell ancestor", arguments: [
        // Recorded from dev-hook.sh under Claude Code in VS Code.
        PIDCase("recorded chain", [(64166, "zsh"), (64157, "zsh"), (61364, "claude"), (42791, "CodeHelperPlugin")], 61364),
        PIDCase("shell exec'd the helper", [(500, "claude")], 500),
        PIDCase("only shells", [(1, "sh"), (2, "bash"), (3, "dash"), (4, "fish")], nil),
        PIDCase("empty chain", [], nil),
        PIDCase("login shell shown as -zsh", [(10, "-zsh"), (20, "claude")], 20),
    ])
    func agentPID(_ testCase: PIDCase) {
        let host = HostInfo(hookPID: 999, processChain: testCase.chain)

        #expect(host.agentPID == testCase.expected)
    }

    @Test("No process chain means no agent PID")
    func noChainNoPID() {
        #expect(HostInfo(hookPID: 999, processChain: nil).agentPID == nil)
    }
}

struct PIDCase: Sendable, CustomTestStringConvertible {
    let name: String
    let chain: [ProcessChainEntry]
    let expected: Int32?
    var testDescription: String { name }

    init(_ name: String, _ chain: [(Int32, String)], _ expected: Int32?) {
        self.name = name
        self.chain = chain.map { ProcessChainEntry(pid: $0.0, name: $0.1) }
        self.expected = expected
    }
}
