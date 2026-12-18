import Foundation
import Testing
@testable import TetherCore

/// HookInstaller with AntigravityHookFormat, in a temp folder standing in for the home folder (`gemini` = ~/.gemini).
/// CLAUDE.md decision 6: every installer is tested on existing hooks, malformed files, symlinks and repeated installs.
@Suite struct AntigravityInstallerTests {
    static let helper = "/Applications/Tether.app/Contents/Helpers/tether-hook"
    static let events = ["SessionStart", "PreInvocation", "PreToolUse", "PostToolUse", "Stop"]

    let tmp: TempFolder
    init() throws { tmp = try TempFolder() }

    func installer(helper: String = helper) -> HookInstaller {
        HookInstaller(format: AntigravityHookFormat(geminiDir: tmp.path("gemini"), helperPath: helper),
                      supportDir: tmp.path("support"))
    }

    var hooksPath: String { tmp.path("gemini/config/hooks.json") }

    func makeProductFolder(_ name: String = "antigravity") throws {
        try FileManager.default.createDirectory(atPath: tmp.path("gemini/\(name)"), withIntermediateDirectories: true)
    }

    @Test("Only ~/.gemini (Gemini CLI) isn't Antigravity: nothing is detected or written")
    func geminiAloneNotDetected() throws {
        try FileManager.default.createDirectory(atPath: tmp.path("gemini/config"), withIntermediateDirectories: true)
        #expect(installer().launch() == .notDetected)
        #expect(!FileManager.default.fileExists(atPath: hooksPath))
    }

    @Test("Any Antigravity product folder counts; with no config folder yet, it and hooks.json are created",
          arguments: ["antigravity", "antigravity-ide", "antigravity-cli"])
    func installsFresh(product: String) throws {
        try makeProductFolder(product)
        let result = installer().launch()
        #expect(result == .installed(.init(path: hooksPath, events: Self.events, added: Self.events, removed: [],
                                           createdFile: true)))
        let written = try OrderedJSON.parse(try #require(tmp.read("gemini/config/hooks.json")))
        #expect(written == .object([.init("tether", try AntigravityHookConfigTests.expectedEntry())]))
        #expect(installer().record?.status == .installed)
    }

    // MARK: Guards (CLAUDE.md decision 6). The engine is HookInstaller, already tested with Claude Code; these check it
    // with Antigravity's file and format.

    @Test("An existing hooks.json: the user's entries stay, the original is backed up, its permissions kept")
    func existingFile() throws {
        try makeProductFolder()
        try tmp.write(AntigravityHookConfigTests.userFile, to: "gemini/config/hooks.json", permissions: 0o600)
        guard case .installed = installer().launch() else { Issue.record("not installed"); return }

        let written = try OrderedJSON.parse(try #require(tmp.read("gemini/config/hooks.json")))
        #expect(try AntigravityHookConfig.removing(from: written) == (try OrderedJSON.parse(AntigravityHookConfigTests.userFile)))
        #expect(try tmp.permissions("gemini/config/hooks.json") == 0o600)
        let backups = try FileManager.default.contentsOfDirectory(atPath: tmp.path("support/backups"))
        #expect(backups.count == 1 && backups[0].hasPrefix("antigravity-hooks.json."))
        #expect(tmp.read("support/backups/\(backups[0])") == AntigravityHookConfigTests.userFile)
    }

    @Test("Malformed, schema-breaking or foreign-entry files are refused and left byte for byte", arguments: [
        (#"{"lint": {"Stop": [],}}"#, HookInstaller.Refusal.malformed),
        (#"{"lint": {"Stop": [{"type": "http"}]}}"#, .unexpectedShape("lint.Stop")),
        (#"{"tether": {"Stop": [{"type": "command", "command": "echo mine"}]}}"#, .unexpectedShape("tether")),
    ])
    func refusesBadFile(text: String, refusal: HookInstaller.Refusal) throws {
        try makeProductFolder()
        try tmp.write(text, to: "gemini/config/hooks.json")
        #expect(installer().launch() == .refused(refusal))
        #expect(tmp.read("gemini/config/hooks.json") == text)
        #expect(installer().record == nil)
    }

    @Test("Undo restores the original bytes, and the next launch doesn't reinstall")
    func undoRestores() throws {
        try makeProductFolder()
        try tmp.write(AntigravityHookConfigTests.userFile, to: "gemini/config/hooks.json")
        _ = installer().launch()
        try installer().uninstall()
        #expect(tmp.read("gemini/config/hooks.json") == AntigravityHookConfigTests.userFile)
        #expect(installer().launch() == .declined)
        #expect(tmp.read("gemini/config/hooks.json") == AntigravityHookConfigTests.userFile)
    }

    @Test("A hooks.json Tether created is deleted again on Undo")
    func undoDeletesCreatedFile() throws {
        try makeProductFolder()
        _ = installer().launch()
        try installer().uninstall()
        #expect(!FileManager.default.fileExists(atPath: hooksPath))
    }

    @Test("Undo after the user edited the file removes only Tether's entry and keeps their edit")
    func undoAfterEdit() throws {
        try makeProductFolder()
        _ = installer().launch()
        var edited = try OrderedJSON.parse(try #require(tmp.read("gemini/config/hooks.json")))
        edited["mine"] = .object([.init("Stop", .array([]))])
        try tmp.write(edited.printed() + "\n", to: "gemini/config/hooks.json")
        try installer().uninstall()
        #expect(try OrderedJSON.parse(try #require(tmp.read("gemini/config/hooks.json"))) ==
                .object([.init("mine", .object([.init("Stop", .array([]))]))]))
    }

    @Test("A moved app is repaired on launch, and the launch after that changes nothing")
    func movedAppRepaired() throws {
        try makeProductFolder()
        _ = installer(helper: "/Users/dev/Downloads/Tether.app/Contents/Helpers/tether-hook").launch()
        #expect(installer().launch() == .updated(.init(path: hooksPath, events: Self.events, added: [], removed: [])))
        #expect(try OrderedJSON.parse(try #require(tmp.read("gemini/config/hooks.json")))["tether"] ==
                (try AntigravityHookConfigTests.expectedEntry()))
        #expect(installer().launch() == .unchanged)
    }

    @Test("Tether's entry removed by hand counts as declined: launch doesn't put it back")
    func removedByHand() throws {
        try makeProductFolder()
        _ = installer().launch()
        try tmp.write("{}\n", to: "gemini/config/hooks.json")
        #expect(installer().launch() == .declined)
        #expect(tmp.read("gemini/config/hooks.json") == "{}\n")
    }

    @Test("Through a symlinked hooks.json: the link survives and Undo restores the target exactly")
    func symlink() throws {
        try makeProductFolder()
        try tmp.write(AntigravityHookConfigTests.userFile, to: "dotfiles/hooks.json")
        try FileManager.default.createDirectory(atPath: tmp.path("gemini/config"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: hooksPath, withDestinationPath: tmp.path("dotfiles/hooks.json"))

        guard case .installed = installer().launch() else { Issue.record("not installed"); return }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: hooksPath) == tmp.path("dotfiles/hooks.json"))
        #expect(tmp.read("dotfiles/hooks.json")!.contains("tether-hook"))

        try installer().uninstall()
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: hooksPath) == tmp.path("dotfiles/hooks.json"))
        #expect(tmp.read("dotfiles/hooks.json") == AntigravityHookConfigTests.userFile)
    }

    @Test("The change says whether Tether created the file, so the notice doesn't promise a backup that doesn't exist")
    func changeSaysCreated() throws {
        try makeProductFolder()
        guard case .installed(let created) = installer().launch() else { Issue.record("not installed"); return }
        #expect(created.createdFile)

        try installer().uninstall()
        try tmp.write("{}\n", to: "gemini/config/hooks.json")
        #expect(try installer().install().createdFile == false)
    }
}
