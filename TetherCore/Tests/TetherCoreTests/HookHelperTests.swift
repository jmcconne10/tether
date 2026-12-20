import Foundation
import Synchronization
import Testing
@testable import TetherCore

@Suite struct HookHelperTests {
    static let host = HostInfo(hookPID: 900, processChain: [
        ProcessChainEntry(pid: 800, name: "zsh"),
        ProcessChainEntry(pid: 700, name: "claude", flags: ["-p"]),
    ], tty: "/dev/ttys004")
    static let receivedAt = Date(timeIntervalSince1970: 1_797_500_000)  // 2026-12-17T…Z, whole seconds

    @Test("The envelope decodes as v1 with the agent, host and time, and the payload bytes unmodified")
    func envelopeRoundTrips() throws {
        // "1.50" and the key order would both change if the helper re-encoded the payload.
        let payload = #"{"session_id":"s1","hook_event_name":"Stop","n":1.50}"#
        let data = try #require(HookHelper.envelope(
            agent: "claude-code", payload: Data(payload.utf8), host: Self.host, receivedAt: Self.receivedAt))

        let decoded = try Envelope.decode(data)
        #expect(decoded.agent == "claude-code")
        #expect(decoded.payloadFormat == .native)
        #expect(decoded.receivedAt == Self.receivedAt)
        #expect(decoded.host == Self.host)
        #expect(decoded.host?.agentPID == 700)
        #expect(String(decoding: data, as: UTF8.self).contains(#""payload":"# + payload))
    }

    @Test("Payloads that shouldn't be sent produce no envelope", arguments: [
        ("claude-code", ""), ("claude-code", "   "), ("claude-code", "[1]"), ("claude-code", "not json"),
        ("claude-code", #"{"a":1} trailing"#), ("Claude Code", #"{"a":1}"#), ("", #"{"a":1}"#),
    ])
    func rejectedPayloads(agent: String, payload: String) {
        #expect(HookHelper.envelope(agent: agent, payload: Data(payload.utf8), host: Self.host,
                                    receivedAt: Self.receivedAt) == nil)
    }

    @Test("A payload over the cap produces no envelope")
    func oversizedPayload() {
        var payload = Data(#"{"x":""#.utf8)
        payload.append(Data(repeating: UInt8(ascii: "a"), count: HookHelper.maxPayloadBytes))
        payload.append(Data(#""}"#.utf8))
        #expect(HookHelper.envelope(agent: "claude-code", payload: payload, host: Self.host,
                                    receivedAt: Self.receivedAt) == nil)
    }

    @Test("Only option names are kept from a process's arguments, never values or prompts", arguments: [
        (["claude", "-p", "write a poem", "--model", "opus"], ["-p", "--model"]),
        // An option's inline value is dropped.
        (["claude", "--append-system-prompt=secret text", "-c"], ["--append-system-prompt", "-c"]),
        // A prompt that starts with "-" but has spaces or other characters isn't an option.
        (["claude", "-p", "-explain this", "--print"], ["-p", "--print"]),
        // argv[0] is the program, and everything after "--" is positional.
        (["-zsh"], []),
        (["node", "cli.js", "--", "--not-an-option"], []),
        (["claude"], []),
    ])
    func flagsKeepOnlyOptionNames(arguments: [String], expected: [String]) {
        #expect(HookHelper.flags(fromArguments: arguments) == expected)
    }

    // MARK: run

    /// A process table from a dictionary. Records lookups so a test can check that no work was done.
    final class FakeProcesses: ProcessInspector {
        let table: [Int32: ProcessSnapshot]
        let lookups = Mutex(0)
        init(_ snapshots: [ProcessSnapshot]) { table = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.pid, $0) }) }
        func snapshot(pid: Int32) -> ProcessSnapshot? {
            lookups.withLock { $0 += 1 }
            return table[pid]
        }
    }

    final class RecordingSender: EnvelopeSender {
        let sent = Mutex<[(Data, String)]>([])
        func send(_ data: Data, toSocketAt path: String) { sent.withLock { $0.append((data, path)) } }

        let reply: Data?
        let timeouts = Mutex<[TimeInterval]>([])
        init(reply: Data? = nil) { self.reply = reply }
        func request(_ data: Data, toSocketAt path: String, timeout: TimeInterval) -> Data? {
            send(data, toSocketAt: path)
            timeouts.withLock { $0.append(timeout) }
            return reply
        }
    }

    // M9 plan, decisions 2 and 3. Claude Code's timeout for this hook is 600 s.
    @Test("With --wait the helper returns the app's JSON answer, and anything else as no answer", arguments: [
        (["--wait"], #"{"ok":true}"#, #"{"ok":true}"#),
        (["--wait"], #"{"ok":tr"#, nil),  // the app quit halfway
        (["--wait"], nil, nil),
        ([], #"{"ok":true}"#, nil),
    ] as [([String], String?, String?)])
    func waitsForAnswer(options: [String], reply: String?, expected: String?) throws {
        let sender = RecordingSender(reply: reply.map { Data($0.utf8) })
        let output = HookHelper.run(arguments: ["tether-hook", "claude-code"] + options, stdin: Self.stop,
                                    socketPath: try socketStandIn(), hookPID: 900, parentPID: 800, now: Self.receivedAt,
                                    inspector: FakeProcesses(Self.processes), sender: sender)
        #expect(output == expected.map { Data($0.utf8) })
        #expect(sender.sent.withLock { $0.count } == 1)
        #expect(sender.timeouts.withLock { $0 } == (options.isEmpty ? [] : [590]))
    }

    static let processes = [
        ProcessSnapshot(pid: 800, parentPID: 700, name: "sh", arguments: ["sh", "-c", "exec tether-hook"]),
        ProcessSnapshot(pid: 700, parentPID: 600, name: "claude", tty: "/dev/ttys004",
                        arguments: ["claude", "--permission-mode", "default", "fix the bug"]),
        ProcessSnapshot(pid: 600, parentPID: 1, name: "zsh", tty: "/dev/ttys004", arguments: ["-zsh"]),
        ProcessSnapshot(pid: 1, parentPID: 0, name: "launchd"),
    ]
    static let stop = Data(#"{"session_id":"s1","hook_event_name":"Stop"}"#.utf8)

    /// A temp folder holding a file at the socket path, standing in for the app's socket.
    func socketStandIn() throws -> String {
        let dir = FileManager.default.temporaryDirectory.appending(path: "th-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appending(path: "s").path
        FileManager.default.createFile(atPath: path, contents: nil)
        return path
    }

    @Test("With no socket the helper sends nothing and doesn't inspect processes")
    func noSocketDoesNothing() {
        let processes = FakeProcesses(Self.processes), sender = RecordingSender()
        HookHelper.run(arguments: ["tether-hook", "claude-code"], stdin: Self.stop,
                       socketPath: "/nonexistent/tether.sock", hookPID: 900, parentPID: 800,
                       now: Self.receivedAt, inspector: processes, sender: sender)
        #expect(sender.sent.withLock { $0.isEmpty })
        #expect(processes.lookups.withLock { $0 } == 0)
    }

    @Test("The helper sends one envelope with the ancestor chain up to launchd, flags and the tty")
    func sendsEnvelopeWithChain() throws {
        let path = try socketStandIn()
        let sender = RecordingSender()
        HookHelper.run(arguments: ["tether-hook", "claude-code"], stdin: Self.stop, socketPath: path,
                       hookPID: 900, parentPID: 800, now: Self.receivedAt,
                       inspector: FakeProcesses(Self.processes), sender: sender)

        let sent = sender.sent.withLock { $0 }
        try #require(sent.count == 1)
        #expect(sent[0].1 == path)
        let envelope = try Envelope.decode(sent[0].0)
        #expect(envelope.agent == "claude-code")
        #expect(envelope.host == HostInfo(hookPID: 900, processChain: [
            ProcessChainEntry(pid: 800, name: "sh", flags: ["-c"]),
            ProcessChainEntry(pid: 700, name: "claude", flags: ["--permission-mode"]),
            ProcessChainEntry(pid: 600, name: "zsh"),
        ], tty: "/dev/ttys004"))
    }

    @Test("The ancestor chain is capped")
    func chainIsCapped() throws {
        let deep = (2...100).map { ProcessSnapshot(pid: Int32($0), parentPID: Int32($0 - 1), name: "p\($0)") }
        let sender = RecordingSender()
        HookHelper.run(arguments: ["tether-hook", "claude-code"], stdin: Self.stop, socketPath: try socketStandIn(),
                       hookPID: 101, parentPID: 100, now: Self.receivedAt,
                       inspector: FakeProcesses(deep), sender: sender)
        let envelope = try Envelope.decode(try #require(sender.sent.withLock { $0.first?.0 }))
        #expect(envelope.host?.processChain?.map(\.pid) == Array((89...100).reversed()))
    }

    @Test("--event <name> is passed through as the envelope's hook_event, reduced to a safe name", arguments: [
        (["tether-hook", "antigravity", "--event", "PreToolUse"], "PreToolUse"),
        (["tether-hook", "antigravity", "--event", "Pre Tool\"Use"], "PreToolUse"),
        (["tether-hook", "antigravity", "--event"], nil),
        (["tether-hook", "antigravity", "--event", "!!"], nil),
        (["tether-hook", "antigravity"], nil),
    ] as [([String], String?)])
    func eventArgumentReachesEnvelope(arguments: [String], expected: String?) throws {
        let sender = RecordingSender()
        HookHelper.run(arguments: arguments, stdin: Data(#"{"conversationId":"c1"}"#.utf8),
                       socketPath: try socketStandIn(), hookPID: 900, parentPID: 800, now: Self.receivedAt,
                       inspector: FakeProcesses(Self.processes), sender: sender)
        let envelope = try Envelope.decode(try #require(sender.sent.withLock { $0.first?.0 }))
        #expect(envelope.hookEvent == expected)
    }

    @Test("A missing agent argument sends nothing")
    func missingAgentArgument() throws {
        let sender = RecordingSender()
        HookHelper.run(arguments: ["tether-hook"], stdin: Self.stop, socketPath: try socketStandIn(), hookPID: 900,
                       parentPID: 800, now: Self.receivedAt, inspector: FakeProcesses(Self.processes), sender: sender)
        #expect(sender.sent.withLock { $0.isEmpty })
    }

    @Test("Only allow-listed environment variables are sent")
    func environmentAllowList() throws {
        let environment = ["CLAUDE_PROJECT_DIR": "/w/demo", "ANTHROPIC_API_KEY": "secret", "PATH": "/bin"]
        #expect(HookHelper.allowedEnvironment(environment) == ["CLAUDE_PROJECT_DIR": "/w/demo"])
        #expect(HookHelper.allowedEnvironment(["PATH": "/bin", "CLAUDE_PROJECT_DIR": ""]) == nil)

        var host = Self.host
        host.env = HookHelper.allowedEnvironment(environment)
        let data = try #require(HookHelper.envelope(agent: "claude-code", payload: Data("{}".utf8), host: host,
                                                    receivedAt: Self.receivedAt))
        #expect(try Envelope.decode(data).host?.env == ["CLAUDE_PROJECT_DIR": "/w/demo"])
        #expect(!String(decoding: data, as: UTF8.self).contains("secret"))
    }
}
