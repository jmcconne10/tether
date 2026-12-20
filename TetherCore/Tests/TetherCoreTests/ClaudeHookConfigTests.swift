import Foundation
import Testing
@testable import TetherCore

@Suite struct ClaudeHookConfigTests {
    /// Runs a hook command the way Claude Code does (`sh -c`) and returns its exit status and stdout.
    func runInShell(_ command: String) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (process.terminationStatus, output)
    }

    @Test("The command runs the helper with the agent name, even from a path with a space and a quote")
    func commandRunsHelper() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "it's a \(UUID().uuidString.prefix(6))")
        let helper = dir.appending(path: "Tether.app/Contents/Helpers/tether-hook")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "#!/bin/sh\necho \"ran $1\"\n".write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)

        let result = try runInShell(ClaudeHookConfig.command(helperPath: helper.path))
        #expect(result.status == 0)
        #expect(result.output == "ran claude-code\n")
    }

    @Test("The command exits 0 with no output when the helper is gone")
    func commandFailsOpen() throws {
        let result = try runInShell(ClaudeHookConfig.command(helperPath: "/nonexistent/Tether.app/Contents/Helpers/tether-hook"))
        #expect(result.status == 0)
        #expect(result.output == "")
    }

    @Test("Tether's commands are recognized by the helper's place in an app bundle", arguments: [
        (ClaudeHookConfig.command(helperPath: "/Applications/Tether.app/Contents/Helpers/tether-hook"), true),
        (ClaudeHookConfig.command(helperPath: "/Users/x/DerivedData/Tether.app/Contents/Helpers/tether-hook"), true),
        ("f='/Applications/Tether 2.app/Contents/Helpers/tether-hook'; exec \"$f\" claude-code", true),
        ("/usr/local/bin/tether-hook claude-code", false),         // not inside an app bundle
        ("echo tether-hook", false),
        ("f=\"$HOME/Code/tether/scripts/dev-hook.sh\"; exec \"$f\" claude-code", false),
        ("", false),
    ])
    func recognizesTetherCommands(command: String, expected: Bool) {
        #expect(ClaudeHookConfig.isTetherCommand(command) == expected)
    }

    // MARK: install

    static let helper = "/A/Tether.app/Contents/Helpers/tether-hook"
    /// The command for `helper` as it appears inside a JSON string.
    static let jsonCommand = #"f='/A/Tether.app/Contents/Helpers/tether-hook'; [ -x \"$f\" ] || exit 0; exec \"$f\" claude-code"#

    func install(_ events: [String], into text: String, helper: String = helper) throws -> String {
        let document = try OrderedJSONDocument(data: Data(text.utf8))
        let result = try ClaudeHookConfig.installing(events: events, helperPath: helper, into: document.value)
        return String(decoding: OrderedJSONDocument(value: result, indent: document.indent, trailing: document.trailing).data(),
                      as: UTF8.self)
    }

    @Test("Installing into an empty settings file adds a hooks object with one group per event")
    func installIntoEmpty() throws {
        #expect(try install(["Stop", "SessionEnd"], into: "{}\n") == """
        {
          "hooks": {
            "Stop": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "\(Self.jsonCommand)",
                    "timeout": 5
                  }
                ]
              }
            ],
            "SessionEnd": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "\(Self.jsonCommand)",
                    "timeout": 5
                  }
                ]
              }
            ]
          }
        }

        """)
    }

    // M9 plan, decisions 2 and 3: only this hook waits, for less time than Claude allows it.
    @Test("The PermissionRequest hook waits for an answer and gets a longer timeout")
    func permissionRequestHookWaits() throws {
        let installed = try install(["PermissionRequest"], into: "{}")
        #expect(installed.contains(#"exec \"$f\" claude-code --wait""#))
        #expect(installed.contains(#""timeout": 600"#))
    }

    @Test("Installing keeps the user's settings and hooks, including a shared matcher group, and appends ours")
    func installKeepsUserHooks() throws {
        let original = """
        {
          "model": "opus",
          "hooks": {
            "Stop": [
              {
                "matcher": "",
                "hooks": [
                  {
                    "type": "command",
                    "command": "say done"
                  }
                ]
              }
            ],
            "PreCompact": []
          },
          "theme": "dark"
        }
        """
        #expect(try install(["Stop"], into: original) == """
        {
          "model": "opus",
          "hooks": {
            "Stop": [
              {
                "matcher": "",
                "hooks": [
                  {
                    "type": "command",
                    "command": "say done"
                  }
                ]
              },
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "\(Self.jsonCommand)",
                    "timeout": 5
                  }
                ]
              }
            ],
            "PreCompact": []
          },
          "theme": "dark"
        }
        """)
    }

    @Test("Installing twice gives the same file as installing once")
    func installIsIdempotent() throws {
        let original = #"{"model": "opus", "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "say done"}]}]}}"#
        let once = try install(["Stop", "SessionEnd"], into: original)
        #expect(try install(["Stop", "SessionEnd"], into: once) == once)
    }

    @Test("A moved helper is repaired in place, without moving our group past the user's later groups")
    func repairsMovedHelper() throws {
        let installed = """
        {
          "hooks": {
            "Stop": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "f='/Old/Tether.app/Contents/Helpers/tether-hook'; exec \\"$f\\" claude-code",
                    "timeout": 5
                  }
                ]
              },
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "say done"
                  }
                ]
              }
            ]
          }
        }
        """
        #expect(try install(["Stop"], into: installed) == """
        {
          "hooks": {
            "Stop": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "\(Self.jsonCommand)",
                    "timeout": 5
                  }
                ]
              },
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "say done"
                  }
                ]
              }
            ]
          }
        }
        """)
    }

    @Test("Events no longer wanted lose our entries, and lists left empty are dropped")
    func dropsUnwantedEvents() throws {
        let installed = try install(["Stop", "Interrupt"], into: #"{"theme": "dark"}"#)
        let expected = try install(["Stop"], into: #"{"theme": "dark"}"#)
        #expect(try install(["Stop"], into: installed) == expected)
    }

    // MARK: remove

    func remove(from text: String) throws -> String {
        let document = try OrderedJSONDocument(data: Data(text.utf8))
        let result = try ClaudeHookConfig.removing(from: document.value)
        return String(decoding: OrderedJSONDocument(value: result, indent: document.indent, trailing: document.trailing).data(),
                      as: UTF8.self)
    }

    @Test("Install then uninstall gives back the original bytes", arguments: [
        "{}\n",
        "{\n  \"model\": \"opus\",\n  \"theme\": \"dark\"\n}\n",
        """
        {
          "hooks": {
            "Stop": [
              {
                "matcher": "",
                "hooks": [
                  {
                    "type": "command",
                    "command": "say done"
                  }
                ]
              }
            ],
            "PreCompact": [],
            "Notification": [
              {
                "matcher": "idle_prompt",
                "hooks": [
                  {
                    "type": "command",
                    "command": "afplay /System/Library/Sounds/Ping.aiff",
                    "timeout": 3
                  }
                ]
              }
            ]
          },
          "env": {
            "FOO": "1"
          }
        }

        """,
        // 4-space indent, no trailing newline, a user hook on an event we also hook.
        "{\n    \"hooks\": {\n        \"SessionEnd\": [\n            {\n                \"hooks\": [\n                    {\n                        \"type\": \"command\",\n                        \"command\": \"echo bye\"\n                    }\n                ]\n            }\n        ]\n    }\n}",
    ])
    func installThenRemoveRestores(original: String) throws {
        let installed = try install(ClaudeHookEvents.events(for: ClaudeVersion(2, 1, 352)), into: original)
        #expect(installed != original)
        #expect(try remove(from: installed) == original)
    }

    @Test("A Tether hook inside the user's own group is removed and the user's hook stays")
    func removeFromSharedGroup() throws {
        let shared = """
        {
          "hooks": {
            "Stop": [
              {
                "matcher": "",
                "hooks": [
                  {
                    "type": "command",
                    "command": "\(Self.jsonCommand)",
                    "timeout": 5
                  },
                  {
                    "type": "command",
                    "command": "say done"
                  }
                ]
              }
            ]
          }
        }
        """
        #expect(try remove(from: shared) == """
        {
          "hooks": {
            "Stop": [
              {
                "matcher": "",
                "hooks": [
                  {
                    "type": "command",
                    "command": "say done"
                  }
                ]
              }
            ]
          }
        }
        """)
    }

    @Test("Known edge: the user's own empty list for an event we hook is dropped on uninstall")
    func emptyUserListIsDropped() throws {
        // After install the list holds only our group, so uninstall can't tell it from a list we created.
        // Claude Code treats a missing and an empty list the same; Undo of an unchanged file restores the
        // backup bytes instead (ClaudeInstaller), so this only shows after someone else edited the file.
        let installed = try install(["SessionEnd"], into: #"{"hooks": {"SessionEnd": []}}"#)
        #expect(try remove(from: installed) == "{}")
    }

    @Test("Settings with an unexpected shape are refused", arguments: [
        ("[]", "top level"),
        (#""text""#, "top level"),
        (#"{"hooks": []}"#, "hooks"),
        (#"{"hooks": "none"}"#, "hooks"),
        (#"{"hooks": {"Stop": {"hooks": []}}}"#, "hooks.Stop"),
    ])
    func unexpectedShapeRefused(text: String, part: String) throws {
        let value = try OrderedJSON.parse(text)
        #expect(throws: ClaudeHookConfig.ShapeError.unexpected(part)) {
            try ClaudeHookConfig.installing(events: ["Stop"], helperPath: Self.helper, into: value)
        }
    }

    @Test("An odd value under an event we don't install is left alone")
    func unrelatedOddValueKept() throws {
        let original = #"{"hooks": {"PreCompact": "x"}}"#
        let installed = try install(["Stop"], into: original)
        #expect(try remove(from: installed) == "{\n  \"hooks\": {\n    \"PreCompact\": \"x\"\n  }\n}")
    }
}
