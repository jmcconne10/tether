import Foundation
import Testing
@testable import TetherCore

/// Loads a recorded payload from Tests/TetherCoreTests/Fixtures/<agent>/<name>.json.
enum Fixture {
    static func data(_ agent: String, _ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json",
                                                 subdirectory: "Fixtures/\(agent)"))
        return try Data(contentsOf: url)
    }

    static func payload(_ agent: String, _ name: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data(agent, name))
    }

    /// The fixture wrapped in an envelope, as the hook helper would send it.
    static func envelope(_ agent: String, _ name: String, host: HostInfo? = nil,
                         receivedAt: Date? = Date(timeIntervalSince1970: 1_797_538_743)) throws -> Envelope {
        Envelope(agent: agent, receivedAt: receivedAt, host: host, payload: try payload(agent, name))
    }
}
