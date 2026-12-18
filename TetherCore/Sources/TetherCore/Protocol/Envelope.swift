import Foundation

/// One ancestor of the hook process, nearest first (docs/protocol.md §1).
public struct ProcessChainEntry: Sendable, Equatable, Decodable {
    public var pid: Int32
    public var name: String
    public var bundleID: String?

    public init(pid: Int32, name: String, bundleID: String? = nil) {
        self.pid = pid
        self.name = name
        self.bundleID = bundleID
    }

    private enum CodingKeys: String, CodingKey {
        case pid, name
        case bundleID = "bundle_id"
    }
}

/// What the hook helper knows about the process that ran the hook. Named `HostInfo` because Foundation
/// already has a `Host` type.
public struct HostInfo: Sendable, Equatable, Decodable {
    public var hookPID: Int32?
    public var processChain: [ProcessChainEntry]?

    public init(hookPID: Int32? = nil, processChain: [ProcessChainEntry]? = nil) {
        self.hookPID = hookPID
        self.processChain = processChain
    }

    /// The agent's own PID: the first ancestor that isn't a shell, because agents run hooks through
    /// `sh -c` (docs/protocol.md §1). Used for the liveness check. nil when unknown.
    public var agentPID: Int32? {
        // A login shell's name has a leading "-" (e.g. "-zsh"), so strip it before comparing.
        processChain?.first { !Self.shells.contains(String($0.name.trimmingPrefix("-"))) }?.pid
    }

    private static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish"]

    private enum CodingKeys: String, CodingKey {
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
    public var payload: JSONValue

    private enum CodingKeys: String, CodingKey {
        case v, agent, host, payload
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
        payload = try container.decode(JSONValue.self, forKey: .payload)
        guard case .object = payload else {
            throw DecodingError.dataCorruptedError(forKey: .payload, in: container, debugDescription: "payload must be an object")
        }
    }

    public init(agent: String, payloadFormat: PayloadFormat = .native, receivedAt: Date? = nil,
                host: HostInfo? = nil, payload: JSONValue) {
        self.agent = agent
        self.payloadFormat = payloadFormat
        self.receivedAt = receivedAt
        self.host = host
        self.payload = payload
    }

    /// Decodes an envelope, or wraps a bare Claude Code payload (no `v` and `agent` keys) as one.
    /// Bare payloads come from the hand test `echo '{"hook_event_name":…}' | nc -U …` (docs/protocol.md §1).
    public static func decode(_ data: Data) throws -> Envelope {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let json = try decoder.decode(JSONValue.self, from: data)
        if case .object(let fields) = json, fields["v"] == nil, fields["agent"] == nil {
            return Envelope(agent: "claude-code", payload: json)
        }
        return try decoder.decode(Envelope.self, from: data)
    }
}
