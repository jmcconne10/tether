import Foundation
import Testing
@testable import TetherCore

/// docs/protocol.md §5, "Wi-Fi setup".
@Suite struct KeypadWifiSetupTests {
    private let key = Data((0..<32).map { UInt8($0) })
    private let hexKey = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"

    private func fields(_ setup: KeypadWifiSetup?) throws -> [String: String] {
        let line = try #require(setup).line
        #expect(line.last == UInt8(ascii: "\n") && line.count { $0 == UInt8(ascii: "\n") } == 1)
        let object = try JSONSerialization.jsonObject(with: line) as? [String: Any]
        return try #require(object).mapValues { "\($0)" }
    }

    @Test("The setup is one line with the network, password and key, whatever characters they hold")
    func join() throws {
        #expect(try fields(KeypadWifiSetup(ssid: "Café \"5\"", password: "a\\b\nc", key: key))
            == ["v": "1", "type": "wifi", "ssid": "Café \"5\"", "password": "a\\b\nc", "key": hexKey])
        #expect(try fields(KeypadWifiSetup(ssid: "Open", password: "", key: key))["password"] == "")
    }

    @Test("Forgetting is an empty network name")
    func forget() throws {
        #expect(try fields(.forget) == ["v": "1", "type": "wifi", "ssid": ""])
    }

    @Test("Details the board would refuse are caught before sending, counting bytes and not characters")
    func limits() {
        #expect(KeypadWifiSetup(ssid: String(repeating: "n", count: 32), password: String(repeating: "p", count: 64), key: key) != nil)
        #expect(KeypadWifiSetup(ssid: "", password: "password", key: key) == nil)
        #expect(KeypadWifiSetup(ssid: String(repeating: "é", count: 17), password: "password", key: key) == nil)
        #expect(KeypadWifiSetup(ssid: "Home", password: String(repeating: "p", count: 65), key: key) == nil)
        #expect(KeypadWifiSetup(ssid: "Home", password: "password", key: key.dropLast()) == nil)
    }
}
