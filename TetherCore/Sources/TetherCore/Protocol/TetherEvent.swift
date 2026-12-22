import Foundation

/// The normalized event every adapter produces and the rest of the app consumes.
/// Schema: docs/protocol.md §2.
public struct TetherEvent: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable {
        case sessionStarted = "session.started"
        case turnStarted = "turn.started"
        case toolStarted = "tool.started"
        case toolFinished = "tool.finished"
        case attentionPermission = "attention.permission"
        case attentionInput = "attention.input"
        case turnFinished = "turn.finished"
        case turnInterrupted = "turn.interrupted"
        case turnFailed = "turn.failed"
        case sessionEnded = "session.ended"
    }

    public struct Session: Sendable, Equatable, Codable {
        public var id: String
        public var parentID: String?
        public var subagentID: String?
        public var cwd: String?
        public var workspacePaths: [String]?
        public var transcriptPath: String?
        public var title: String?
        public var interactive: Bool?

        private enum CodingKeys: String, CodingKey {
            case id, cwd, title, interactive
            case parentID = "parent_id"
            case subagentID = "subagent_id"
            case workspacePaths = "workspace_paths"
            case transcriptPath = "transcript_path"
        }
    }

    public struct Tool: Sendable, Equatable, Codable {
        public var name: String?
        public var id: String?
        public var summary: String?
        public var error: String?
        /// On `tool.started`, for agents with no "waiting for approval" hook: after this many milliseconds with no
        /// other event in the session, the app infers an approval wait (ADR 0003, docs/protocol.md §2).
        public var inferApprovalAfterMs: Int?

        private enum CodingKeys: String, CodingKey {
            case name, id, summary, error
            case inferApprovalAfterMs = "infer_approval_after_ms"
        }
    }

    public struct Attention: Sendable, Equatable, Codable {
        public enum Reason: String, Sendable, Codable { case permission, question, idle, elicitation, other }
        public enum Confidence: String, Sendable, Codable { case reported, inferred }
        public var reason: Reason?
        public var message: String?
        public var confidence: Confidence?
    }

    public struct Outcome: Sendable, Equatable, Codable {
        public var reason: String?
        public var error: String?
        public var backgroundWork: Bool?

        private enum CodingKeys: String, CodingKey {
            case reason, error
            case backgroundWork = "background_work"
        }
    }

    /// Present when the hook is waiting for the user's decision (M9). Holds everything the UI needs to show, so the user
    /// never decides on something they can't see.
    public struct Request: Sendable, Equatable, Codable, Identifiable {
        public var id: UUID
        public var options: [PermissionDecision]
        /// When the app stops waiting and leaves the agent's own prompt to decide.
        public var expiresAt: Date?
        /// The whole request as text, with invisible characters escaped.
        public var detail: String
        /// The rules `allow_always` would save, grouped by where, so the user can tell which ones apply everywhere.
        public var always: [AlwaysRules]?

        public init(id: UUID, options: [PermissionDecision], expiresAt: Date? = nil, detail: String,
                    always: [AlwaysRules]? = nil) {
            self.id = id; self.options = options; self.expiresAt = expiresAt; self.detail = detail
            self.always = always
        }

        /// Everything the user must have seen before answering: the request, then what Always would save.
        public var reviewText: String {
            ([detail] + (always ?? []).map { "“Always” allows, for \($0.scope):\n" + $0.rules.joined(separator: "\n") })
                .joined(separator: "\n\n")
        }

        private enum CodingKeys: String, CodingKey {
            case id, options, detail, always
            case expiresAt = "expires_at"
        }
    }

    /// Rules that would all be saved in one place.
    public struct AlwaysRules: Sendable, Equatable, Codable {
        /// Where, in words, e.g. "this project".
        public var scope: String
        /// As the agent writes them, e.g. "Bash(npm test)".
        public var rules: [String]

        public init(scope: String, rules: [String]) {
            self.scope = scope; self.rules = rules
        }
    }

    public var v: Int = 1
    public var id: UUID
    public var time: Date
    public var agent: String
    public var product: String?
    public var session: Session
    public var kind: Kind
    public var tool: Tool?
    public var attention: Attention?
    public var outcome: Outcome?
    public var request: Request?
    /// The tool's input, on permission requests and finished tools: it tells which open request a finished tool answers,
    /// because Claude's `PermissionRequest` has no tool id.
    public var toolInput: JSONValue?
    public var host: HostInfo?
    public var raw: JSONValue?

    private enum CodingKeys: String, CodingKey {
        case v, id, time, agent, product, session, kind, tool, attention, outcome, request, host, raw
        case toolInput = "tool_input"
    }

    public init(id: UUID, time: Date, agent: String, product: String? = nil, session: Session, kind: Kind,
                tool: Tool? = nil, attention: Attention? = nil, outcome: Outcome? = nil,
                request: Request? = nil, toolInput: JSONValue? = nil,
                host: HostInfo? = nil, raw: JSONValue? = nil) {
        self.id = id; self.time = time; self.agent = agent; self.product = product; self.session = session
        self.kind = kind; self.tool = tool; self.attention = attention; self.outcome = outcome
        self.request = request; self.toolInput = toolInput; self.host = host; self.raw = raw
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> TetherEvent {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(TetherEvent.self, from: data)
    }
}
