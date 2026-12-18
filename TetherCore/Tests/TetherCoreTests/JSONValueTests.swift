import Foundation
import Testing
@testable import TetherCore

@Suite struct JSONValueTests {
    @Test("Decodes nested objects, arrays and every scalar type")
    func decodesNestedJSON() throws {
        let json = Data(#"{"s":"x","n":2.5,"b":true,"z":null,"a":[1,"y"],"o":{"k":false}}"#.utf8)

        let value = try JSONDecoder().decode(JSONValue.self, from: json)

        #expect(value == .object([
            "s": .string("x"),
            "n": .number(2.5),
            "b": .bool(true),
            "z": .null,
            "a": .array([.number(1), .string("y")]),
            "o": .object(["k": .bool(false)]),
        ]))
    }

    @Test("The numbers 0 and 1 stay numbers, not booleans")
    func zeroAndOneStayNumbers() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data("[0,1]".utf8))

        #expect(value == .array([.number(0), .number(1)]))
    }
}
