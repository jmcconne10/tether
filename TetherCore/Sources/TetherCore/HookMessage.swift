import Foundation

/// The one field Tether reads in M1 from a Claude Code hook's stdin JSON.
/// M2 replaces this with the full adapter and `TetherEvent` (docs/research.md §7).
public struct HookMessage: Decodable, Sendable, Equatable {
    public let hookEventName: String

    // Claude Code uses snake_case keys; Swift properties use camelCase. CodingKeys maps one to the other.
    // Keys not listed here (session_id, prompt, …) are simply ignored by the decoder.
    private enum CodingKeys: String, CodingKey {
        case hookEventName = "hook_event_name"
    }

    public init(json: Data) throws {
        self = try JSONDecoder().decode(HookMessage.self, from: json)
    }
}
