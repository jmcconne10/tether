import Foundation
import Testing
@testable import TetherCore

@Suite struct ClaudeInstallerTests {
    static let helper = "/Applications/Tether.app/Contents/Helpers/tether-hook"
    static let latest = ClaudeVersion(2, 1, 352)
    static let original = "{\n  \"model\": \"opus\",\n  \"hooks\": {\n    \"Stop\": [\n      {\n        \"hooks\": [\n          {\n            \"type\": \"command\",\n            \"command\": \"say done\"\n          }\n        ]\n      }\n    ]\n  }\n}\n"

    let tmp: TempFolder
    init() throws { tmp = try TempFolder() }

    func installer(helper: String = helper, version: ClaudeVersion? = latest) -> ClaudeInstaller {
        ClaudeInstaller(configDir: tmp.path("claude"), supportDir: tmp.path("support"), helperPath: helper,
                        version: version)
    }

    /// Events with a Tether hook in the settings file on disk, read independently of the installer.
    func tetherEventsOnDisk() throws -> [String] {
        let data = try #require(FileManager.default.contents(atPath: tmp.path("claude/settings.json")))
        guard case .object(let events) = try OrderedJSONDocument(data: data).value["hooks"] else { return [] }
        return events.filter { member in
            guard case .array(let groups) = member.value else { return false }
            return groups.contains { group in
                guard case .array(let hooks) = group["hooks"] else { return false }
                return hooks.contains { hook in
                    if case .string(let command) = hook["command"] { return command.contains("/Contents/Helpers/tether-hook") }
                    return false
                }
            }
        }.map(\.key)
    }

    func backups() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: tmp.path("support/backups"))) ?? []
    }

    @Test("First launch installs, backs up the original, records it, and reports what's on disk")
    func firstLaunchInstalls() throws {
        try tmp.write(Self.original, to: "claude/settings.json")
        let result = installer().launch()

        // The file already had a Stop list, so our Stop hook joins it in place and new events follow.
        let all = ["Stop", "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
                   "PermissionRequest", "Notification", "StopFailure", "Interrupt", "SessionEnd"]
        #expect(result == .installed(.init(path: tmp.path("claude/settings.json"), events: all, added: all, removed: [])))
        #expect(try tetherEventsOnDisk() == all)
        #expect(tmp.read("claude/settings.json")!.contains("say done"))
        let backup = try #require(backups().first)
        #expect(tmp.read("support/backups/\(backup)") == Self.original)
        #expect(installer().record?.status == .installed)
    }

    @Test("No Claude config folder means nothing is detected and nothing is written")
    func notDetected() throws {
        #expect(installer().launch() == .notDetected)
        #expect(!FileManager.default.fileExists(atPath: tmp.path("claude")))
        #expect(installer().record == nil)
    }

    @Test("A malformed or oddly shaped settings file is refused and left untouched", arguments: [
        ("{\"model\": \"opus\",}", ClaudeInstaller.Refusal.malformed),
        ("{\"hooks\": []}", ClaudeInstaller.Refusal.unexpectedShape("hooks")),
    ])
    func refusesBadFile(text: String, refusal: ClaudeInstaller.Refusal) throws {
        try tmp.write(text, to: "claude/settings.json")
        #expect(installer().launch() == .refused(refusal))
        #expect(tmp.read("claude/settings.json") == text)
        #expect(backups().isEmpty)
        #expect(installer().record == nil)
    }

    // MARK: undo / uninstall

    @Test("Undo restores the original bytes, and the next launch doesn't reinstall")
    func undoRestoresExactlyAndSticks() throws {
        try tmp.write(Self.original, to: "claude/settings.json")
        _ = installer().launch()
        try installer().uninstall()

        #expect(tmp.read("claude/settings.json") == Self.original)
        #expect(installer().record?.status == .declined)

        #expect(installer().launch() == .declined)
        #expect(tmp.read("claude/settings.json") == Self.original)
        #expect(backups().count == 1)
    }

    @Test("A settings file Tether created is deleted again on Undo")
    func undoDeletesCreatedFile() throws {
        try FileManager.default.createDirectory(atPath: tmp.path("claude"), withIntermediateDirectories: true)
        guard case .installed = installer().launch() else { Issue.record("expected an install"); return }
        #expect(try tetherEventsOnDisk() == ClaudeHookEvents.events(for: Self.latest))
        try installer().uninstall()
        #expect(tmp.read("claude/settings.json") == nil)
    }

    @Test("Undo after someone else edited the file removes only our hooks and keeps their edit")
    func undoAfterExternalEdit() throws {
        try tmp.write(Self.original, to: "claude/settings.json")
        _ = installer().launch()
        let edited = tmp.read("claude/settings.json")!.replacingOccurrences(of: "\"opus\"", with: "\"sonnet\"")
        try tmp.write(edited, to: "claude/settings.json")

        try installer().uninstall()
        #expect(tmp.read("claude/settings.json") == Self.original.replacingOccurrences(of: "\"opus\"", with: "\"sonnet\""))
        #expect(installer().record?.status == .declined)
    }

    @Test("Uninstall with none of our hooks left in the file keeps it byte for byte, whatever its layout", arguments: [
        #"{"model":"opus","hooks":{}}"#,       // valid, just not laid out like Claude Code's own files
        #"{"model":"opus","hooks":"oops"}"#,   // a shape Tether doesn't edit
    ])
    func uninstallWithNothingToRemove(settings: String) throws {
        try tmp.write(Self.original, to: "claude/settings.json")
        _ = installer().launch()
        try tmp.write(settings, to: "claude/settings.json")

        try installer().uninstall()
        #expect(tmp.read("claude/settings.json") == settings)
        #expect(installer().record?.status == .declined)
    }

    @Test("Installing by hand after a decline installs again")
    func manualInstallAfterDecline() throws {
        try tmp.write(Self.original, to: "claude/settings.json")
        _ = installer().launch()
        try installer().uninstall()
        try installer().install()
        #expect(installer().record?.status == .installed)
        #expect(try tetherEventsOnDisk().count == ClaudeHookEvents.events(for: Self.latest).count)
    }

    // MARK: links whose target is missing

    /// ~/.claude/settings.json as a dotfile manager sets it up: a link to a file in another folder.
    func linkSettingsToDotfiles() throws {
        try FileManager.default.createDirectory(atPath: tmp.path("claude"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: tmp.path("claude/settings.json"),
                                                   withDestinationPath: tmp.path("dotfiles/settings.json"))
    }

    @Test("A link to a missing file is refused as a broken link, and nothing is created")
    func brokenLinkRefused() throws {
        try linkSettingsToDotfiles()
        #expect(installer().launch() == .refused(.brokenLink))
        #expect(tmp.read("dotfiles/settings.json") == nil)
        #expect(installer().record == nil)
    }

    @Test("A link target that's missing at one launch isn't taken as the user removing the hooks", arguments: [false, true])
    func missingTargetIsNotADecline(linkIsTheFolder: Bool) throws {
        try tmp.write(Self.original, to: "dotfiles/settings.json")
        if linkIsTheFolder {
            try FileManager.default.createSymbolicLink(atPath: tmp.path("claude"), withDestinationPath: tmp.path("dotfiles"))
        } else {
            try linkSettingsToDotfiles()
        }
        _ = installer().launch()

        try FileManager.default.moveItem(atPath: tmp.path("dotfiles"), toPath: tmp.path("unmounted"))
        #expect(installer().launch() == .refused(.brokenLink))
        #expect(throws: HookInstaller.Refusal.brokenLink) { try installer().uninstall() }
        #expect(installer().record?.status == .installed)

        try FileManager.default.moveItem(atPath: tmp.path("unmounted"), toPath: tmp.path("dotfiles"))
        #expect(installer().launch() == .unchanged)
    }

    // MARK: later launches

    @Test("A moved app is repaired on launch, and the launch after that changes nothing")
    func repairsMovedApp() throws {
        try tmp.write(Self.original, to: "claude/settings.json")
        _ = installer(helper: "/Users/x/DerivedData/Tether.app/Contents/Helpers/tether-hook").launch()

        let result = installer().launch()
        let events = try tetherEventsOnDisk()
        #expect(result == .updated(.init(path: tmp.path("claude/settings.json"), events: events, added: [], removed: [])))
        #expect(!tmp.read("claude/settings.json")!.contains("DerivedData"))
        #expect(tmp.read("claude/settings.json")!.contains(Self.helper))

        let after = tmp.read("claude/settings.json")
        #expect(installer().launch() == .unchanged)
        #expect(tmp.read("claude/settings.json") == after)
    }

    @Test("After a Claude Code upgrade, launch adds the events the new version supports")
    func addsEventsAfterUpgrade() throws {
        try tmp.write("{}\n", to: "claude/settings.json")
        _ = installer(version: ClaudeVersion(2, 1, 334)).launch()
        guard case .updated(let change) = installer(version: Self.latest).launch() else {
            Issue.record("expected an update"); return
        }
        #expect(change.added == ["Interrupt"])
        #expect(try tetherEventsOnDisk().contains("Interrupt"))
    }

    @Test("Undo after a repair still restores the original bytes")
    func undoAfterRepair() throws {
        try tmp.write(Self.original, to: "claude/settings.json")
        _ = installer(helper: "/Old/Tether.app/Contents/Helpers/tether-hook").launch()
        _ = installer().launch()
        try installer().uninstall()
        #expect(tmp.read("claude/settings.json") == Self.original)
    }

    @Test("Hooks removed by hand count as declined: launch doesn't put them back")
    func removedByHandIsDeclined() throws {
        try tmp.write(Self.original, to: "claude/settings.json")
        _ = installer().launch()
        try tmp.write(Self.original, to: "claude/settings.json")  // the user deleted our entries themselves

        #expect(installer().launch() == .declined)
        #expect(tmp.read("claude/settings.json") == Self.original)
        #expect(installer().record?.status == .declined)
    }

    @Test("A settings file deleted by hand counts as declined")
    func deletedFileIsDeclined() throws {
        try tmp.write(Self.original, to: "claude/settings.json")
        _ = installer().launch()
        try FileManager.default.removeItem(atPath: tmp.path("claude/settings.json"))
        #expect(installer().launch() == .declined)
        #expect(tmp.read("claude/settings.json") == nil)
    }

    @Test("Install and Undo through a symlinked settings.json keep the link and restore the target exactly")
    func symlinkedSettings() throws {
        try tmp.write(Self.original, to: "dotfiles/claude-settings.json", permissions: 0o600)
        try FileManager.default.createDirectory(atPath: tmp.path("claude"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: tmp.path("claude/settings.json"),
                                                   withDestinationPath: tmp.path("dotfiles/claude-settings.json"))
        _ = installer().launch()
        #expect(try tetherEventsOnDisk().count == ClaudeHookEvents.events(for: Self.latest).count)
        try installer().uninstall()

        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: tmp.path("claude/settings.json"))
                == tmp.path("dotfiles/claude-settings.json"))
        #expect(tmp.read("dotfiles/claude-settings.json") == Self.original)
        #expect(try tmp.permissions("dotfiles/claude-settings.json") == 0o600)
    }
}
