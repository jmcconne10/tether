import Foundation

/// One ancestor of the hook process, nearest first (docs/protocol.md §1).
public struct ProcessChainEntry: Sendable, Equatable, Codable {
    public var pid: Int32
    public var name: String
    public var bundleID: String?
    /// The process's command-line options only: arguments that look like `-p` or `--model`, never their
    /// values, because values can hold the user's prompt (`claude -p "…"`). The app uses them to spot
    /// headless runs.
    public var flags: [String]?

    public init(pid: Int32, name: String, bundleID: String? = nil, flags: [String]? = nil) {
        self.pid = pid
        self.name = name
        self.bundleID = bundleID
        self.flags = flags
    }

    private enum CodingKeys: String, CodingKey {
        case pid, name, flags
        case bundleID = "bundle_id"
    }
}

/// What the hook helper knows about the process that ran the hook. Named `HostInfo` because Foundation
/// already has a `Host` type.
public struct HostInfo: Sendable, Equatable, Codable {
    public var hookPID: Int32?
    public var processChain: [ProcessChainEntry]?
    /// The controlling terminal of the hook's process chain, e.g. "/dev/ttys004". For jump-back (M8).
    public var tty: String?
    /// The hook's allow-listed environment variables (`HookHelper.allowedEnvironment`).
    public var env: [String: String]?

    public init(hookPID: Int32? = nil, processChain: [ProcessChainEntry]? = nil, tty: String? = nil,
                env: [String: String]? = nil) {
        self.hookPID = hookPID
        self.processChain = processChain
        self.tty = tty
        self.env = env
    }

    /// The agent's own PID: the first ancestor that isn't a shell, because agents run hooks through
    /// `sh -c` (docs/protocol.md §1). Used for the liveness check. nil when unknown.
    public var agentPID: Int32? { agentProcess?.pid }

    /// The agent's own entry in the chain: the first ancestor that isn't a shell.
    public var agentProcess: ProcessChainEntry? {
        // A login shell's name has a leading "-" (e.g. "-zsh"), so strip it before comparing.
        processChain?.first { !Self.shells.contains(String($0.name.trimmingPrefix("-"))) }
    }

    private static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish"]

    private enum CodingKeys: String, CodingKey {
        case tty, env
        case hookPID = "hook_pid"
        case processChain = "process_chain"
    }
}

/// What arrives on the socket: the agent's raw hook JSON plus who sent it (docs/protocol.md §1).
public struct Envelope: Sendable, Equatable, Decodable {
    public enum PayloadFormat: String, Sendable, Decodable { case native, tether }

    public var agent: String
    public var payloadFormat: PayloadFormat
    public var receivedAt: Date?
    public var host: HostInfo?
    /// The hook command's `--event <name>`, for agents whose payload may not name the event (docs/protocol.md §1).
    public var hookEvent: String?
    public var payload: JSONValue

    private enum CodingKeys: String, CodingKey {
        case v, agent, host, payload
        case hookEvent = "hook_event"
        case payloadFormat = "payload_format"
        case receivedAt = "received_at"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Only v1 is understood. A newer helper talking to an older app is dropped rather than misread.
        guard try container.decode(Int.self, forKey: .v) == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .v, in: container, debugDescription: "unsupported version")
        }
        agent = try container.decode(String.self, forKey: .agent)
        // Optional in the schema, defaulting to native.
        payloadFormat = try container.decodeIfPresent(PayloadFormat.self, forKey: .payloadFormat) ?? .native
        receivedAt = try container.decodeIfPresent(Date.self, forKey: .receivedAt)
        host = try container.decodeIfPresent(HostInfo.self, forKey: .host)
        hookEvent = try container.decodeIfPresent(String.self, forKey: .hookEvent)
        payload = try container.decode(JSONValue.self, forKey: .payload)
        guard case .object = payload else {
            throw DecodingError.dataCorruptedError(forKey: .payload, in: container, debugDescription: "payload must be an object")
        }
    }

    public init(agent: String, payloadFormat: PayloadFormat = .native, receivedAt: Date? = nil,
                host: HostInfo? = nil, hookEvent: String? = nil, payload: JSONValue) {
        self.hookEvent = hookEvent
        self.agent = agent
        self.payloadFormat = payloadFormat
        self.receivedAt = receivedAt
        self.host = host
        self.payload = payload
    }

    /// Decodes an envelope, or wraps a bare Claude Code payload (no `v` and `agent` keys) as one.
    /// Bare payloads come from the hand test `echo '{"hook_event_name":…}' | nc -U …` (docs/protocol.md §1).
    public static func decode(_ data: Data) throws -> Envelope {
        // JSONDecoder allows 512 levels, but decoding JSONValue overflows this queue's stack before that. One level more
        // than the payload's limit, because the envelope wraps it.
        guard !JSONNesting.exceeds(JSONNesting.limit + 1, in: data) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "nested too deeply"))
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let json = try decoder.decode(JSONValue.self, from: data)
        if case .object(let fields) = json, fields["v"] == nil, fields["agent"] == nil {
            return Envelope(agent: "claude-code", payload: json)
        }
        return try decoder.decode(Envelope.self, from: data)
    }
}
