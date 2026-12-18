import Foundation

/// Any JSON value, kept without fixing its shape in advance.
///
/// Used for an agent's raw hook payload (`TetherEvent.raw`) and for the envelope's `payload` before an
/// adapter reads it. `indirect` lets the enum contain itself (arrays and objects of JSONValue).
public indirect enum JSONValue: Sendable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([String: JSONValue])
}

extension JSONValue: Decodable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            // Checked before Double: JSONDecoder would otherwise accept `true` as the number 1.
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }
}
