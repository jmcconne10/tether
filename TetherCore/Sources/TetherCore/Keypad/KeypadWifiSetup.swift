import Foundation

/// The `wifi` message (docs/protocol.md §5), which goes to the board over USB only. It holds the Wi-Fi password, so it's never
/// logged or saved.
public struct KeypadWifiSetup: Sendable {
    /// The message, ending in a newline.
    let line: Data

    public static let maxNameBytes = 32, maxPasswordBytes = 64

    private struct Message: Encodable {
        var v = 1
        var type = "wifi"
        var ssid: String
        var password, key: String?
    }

    /// nil if the board would refuse it: a missing or too long name, a too long password, or a key that isn't 32 bytes.
    public init?(ssid: String, password: String, key: Data) {
        guard (1...Self.maxNameBytes).contains(ssid.utf8.count), password.utf8.count <= Self.maxPasswordBytes,
              key.count == 32 else { return nil }
        self.init(Message(ssid: ssid, password: password, key: key.map { String(format: "%02x", $0) }.joined()))
    }

    /// Makes the board forget its Wi-Fi details.
    public static let forget = KeypadWifiSetup(Message(ssid: ""))

    private init(_ message: Message) {
        // Encoding plain strings can't fail.
        line = ((try? JSONEncoder().encode(message)) ?? Data()) + Data("\n".utf8)
    }
}
