import CryptoKit
import Foundation

/// The key shared with the keypad for Wi-Fi: 32 random bytes, in a file only the user can read.
///
/// Not the Keychain: the development and released copies of Tether can't read each other's items there without a password
/// prompt (M14 plan, step 1).
public struct KeypadKeyFile: Sendable {
    private let path: String

    public init(path: String) { self.path = path }

    /// nil if there's no key, or the file is damaged.
    public func load() -> Data? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines).compactMap(\.hexDigitValue)
        guard digits.count == 64 else { return nil }
        return Data(stride(from: 0, to: 64, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) })
    }

    public func loadOrMake() throws -> Data {
        if let key = load() { return key }
        try delete()  // a damaged file
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: Data((key.map { String(format: "%02x", $0) }.joined() + "\n").utf8))
        try file.close()
        return key
    }

    public func delete() throws {
        if unlink(path) != 0, errno != ENOENT { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }
}
