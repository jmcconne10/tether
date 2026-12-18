import Foundation
import Testing
@testable import TetherCore

/// A fresh temporary folder per test, removed afterwards.
final class TempFolder {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "tf-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    func path(_ name: String) -> String { url.appending(path: name).path }
    func write(_ text: String, to name: String, permissions: Int = 0o644) throws {
        let path = path(name)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: path)
    }
    func read(_ name: String) -> String? {
        FileManager.default.contents(atPath: path(name)).map { String(decoding: $0, as: UTF8.self) }
    }
    func permissions(_ name: String) throws -> Int {
        try FileManager.default.attributesOfItem(atPath: path(name))[.posixPermissions] as! Int
    }
}

@Suite struct ConfigFileStoreTests {
    let store = ConfigFileStore()

    @Test("A missing file reads as nil")
    func missingFile() throws {
        let tmp = try TempFolder()
        #expect(try store.read(tmp.path("settings.json")) == nil)
    }

    @Test("Writing replaces the bytes and keeps the file's permissions")
    func writeKeepsPermissions() throws {
        let tmp = try TempFolder()
        try tmp.write("{}", to: "settings.json", permissions: 0o600)
        let snapshot = try #require(try store.read(tmp.path("settings.json")))
        #expect(snapshot.data == Data("{}".utf8))
        try store.write(Data("{\"a\": 1}".utf8), replacing: snapshot)
        #expect(tmp.read("settings.json") == "{\"a\": 1}")
        #expect(try tmp.permissions("settings.json") == 0o600)
        // No temp files left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.url.path) == ["settings.json"])
    }

    @Test("Writing through a symlink updates the real file and keeps the link")
    func writeThroughSymlink() throws {
        let tmp = try TempFolder()
        try tmp.write("{}", to: "dotfiles/claude.json", permissions: 0o640)
        try FileManager.default.createDirectory(atPath: tmp.path("claude"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: tmp.path("claude/settings.json"),
                                                   withDestinationPath: "../dotfiles/claude.json")

        let snapshot = try #require(try store.read(tmp.path("claude/settings.json")))
        try store.write(Data("{\"b\": 2}".utf8), replacing: snapshot)

        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: tmp.path("claude/settings.json"))
                == "../dotfiles/claude.json")
        #expect(tmp.read("dotfiles/claude.json") == "{\"b\": 2}")
        #expect(try tmp.permissions("dotfiles/claude.json") == 0o640)
    }

    @Test("A file changed since it was read isn't overwritten or deleted")
    func refusesConcurrentChange() throws {
        let tmp = try TempFolder()
        try tmp.write("{}", to: "settings.json")
        let snapshot = try #require(try store.read(tmp.path("settings.json")))
        try tmp.write("{\"claude\": \"saved meanwhile\"}", to: "settings.json")

        #expect(throws: ConfigFileStore.Failure.changedSinceRead) {
            try store.write(Data("{\"ours\": 1}".utf8), replacing: snapshot)
        }
        #expect(throws: ConfigFileStore.Failure.changedSinceRead) { try store.delete(snapshot) }
        #expect(tmp.read("settings.json") == "{\"claude\": \"saved meanwhile\"}")
    }

    @Test("Creating makes a new file and refuses to replace one")
    func createNewFile() throws {
        let tmp = try TempFolder()
        try store.create(Data("{}".utf8), at: tmp.path("settings.json"))
        #expect(tmp.read("settings.json") == "{}")
        #expect(try tmp.permissions("settings.json") == 0o644)
        #expect(throws: ConfigFileStore.Failure.alreadyExists) {
            try store.create(Data("{\"x\": 1}".utf8), at: tmp.path("settings.json"))
        }
        #expect(tmp.read("settings.json") == "{}")
    }

    @Test("Deleting an unchanged file removes it")
    func deleteUnchanged() throws {
        let tmp = try TempFolder()
        try tmp.write("{}", to: "settings.json")
        try store.delete(try #require(try store.read(tmp.path("settings.json"))))
        #expect(tmp.read("settings.json") == nil)
    }
}
