import Foundation

/// Finds where Claude Code keeps its config and which version is installed, from a GUI app. Such an app gets
/// a minimal PATH and none of the user's shell variables, so this asks the user's login shell once (CLAUDE.md
/// decision 6: respect `CLAUDE_CONFIG_DIR`). Every step has a timeout, and it's never run on the main thread.
public enum ClaudeEnvironment {
    /// The login shell's answer, with markers so lines printed by the user's startup files are ignored.
    static let probeScript = #"printf 'TETHER_CLAUDE=%s\nTETHER_CONFIG=%s\n' "$(command -v claude)" "$CLAUDE_CONFIG_DIR""#

    public struct Discovery: Sendable, Equatable {
        public var configDir: String
        public var version: ClaudeVersion?
    }

    /// Where Claude Code installs put the `claude` command, checked after the login shell's answer.
    static func knownLocations(home: String) -> [String] {
        ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
    }

    /// Config folder: `CLAUDE_CONFIG_DIR` from the app's own environment, else from the login shell, else
    /// `~/.claude`. Version: the first `claude --version` that answers; nil if none does (the installer then
    /// assumes an older version and installs fewer events).
    public static func discover(home: String = NSHomeDirectory(),
                                environment: [String: String] = ProcessInfo.processInfo.environment,
                                runner: CommandRunner = CommandRunner()) async -> Discovery {
        let shell = environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        let probe = parseProbe(await runner.run(shell, ["-lc", probeScript], timeout: .seconds(3)) ?? "")
        let configDir = environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            ?? probe.configDir ?? "\(home)/.claude"

        var candidates = knownLocations(home: home)
        if let path = probe.claudePath, path.hasPrefix("/") { candidates.insert(path, at: 0) }
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            if let output = await runner.run(path, ["--version"], timeout: .seconds(5)),
               let version = ClaudeVersion.parse(output) {
                return Discovery(configDir: configDir, version: version)
            }
        }
        return Discovery(configDir: configDir, version: nil)
    }

    struct Probe: Equatable {
        var claudePath: String?
        var configDir: String?
    }

    static func parseProbe(_ output: String) -> Probe {
        var probe = Probe()
        for line in output.split(separator: "\n") {
            if let value = line.wholeMatch(of: /TETHER_CLAUDE=(.+)/)?.1 { probe.claudePath = String(value) }
            if let value = line.wholeMatch(of: /TETHER_CONFIG=(.+)/)?.1 { probe.configDir = String(value) }
        }
        return probe
    }
}

/// Runs a program and returns its stdout, or nil if it fails to start, exits non-zero, or runs past the
/// timeout (then it's terminated).
public struct CommandRunner: Sendable {
    public init() {}

    public func run(_ executable: String, _ arguments: [String], timeout: Duration) async -> String? {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        return await withCheckedContinuation { continuation in
            process.terminationHandler = { finished in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: finished.terminationStatus == 0 && finished.terminationReason == .exit
                                    ? String(decoding: data, as: UTF8.self) : nil)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: nil)
                return
            }
            // Terminating makes the handler above run with a non-exit reason, which resumes with nil.
            Task {
                try? await Task.sleep(for: timeout)
                if process.isRunning { process.terminate() }
            }
        }
    }
}
