import Foundation
import Testing
@testable import TetherCore

@Suite struct KeypadKeyFileTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "tether-key-\(UUID().uuidString)")
    private var path: String { folder.appending(path: "Tether/keypad-key").path }

    @Test("The first use makes a random 32-byte key that only the user can read, and later ones get the same key")
    func makes() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = KeypadKeyFile(path: path)
        #expect(file.load() == nil)
        let key = try file.loadOrMake()
        #expect(key.count == 32 && Set(key).count > 8)
        #expect(try KeypadKeyFile(path: path).loadOrMake() == key)
        #expect(file.load() == key)
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test("After deleting it, the next key is a different one; deleting twice is fine")
    func deletes() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = KeypadKeyFile(path: path)
        let key = try file.loadOrMake()
        try file.delete()
        try file.delete()
        #expect(file.load() == nil)
        #expect(try file.loadOrMake() != key)
    }

    @Test("A damaged file counts as no key, and is replaced at the next setup")
    func damaged() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = KeypadKeyFile(path: path)
        _ = try file.loadOrMake()
        try Data("short".utf8).write(to: URL(filePath: path))
        #expect(file.load() == nil)
        let key = try file.loadOrMake()
        #expect(key.count == 32 && file.load() == key)
    }
}
