import Foundation

/// A Claude Code version, used to decide which hook events it accepts (docs/research.md §4.1).
public struct ClaudeVersion: Sendable, Equatable, Comparable, CustomStringConvertible {
    public var major: Int, minor: Int, patch: Int

    public init(_ major: Int, _ minor: Int, _ patch: Int) {
        (self.major, self.minor, self.patch) = (major, minor, patch)
    }

    /// The first `X.Y.Z` in `claude --version` output, e.g. "2.1.352 (Claude Code)".
    public static func parse(_ output: String) -> ClaudeVersion? {
        guard let match = output.firstMatch(of: /(\d+)\.(\d+)\.(\d+)/),
              let major = Int(match.1), let minor = Int(match.2), let patch = Int(match.3)
        else { return nil }
        return ClaudeVersion(major, minor, patch)
    }

    public static func < (a: ClaudeVersion, b: ClaudeVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }

    public var description: String { "\(major).\(minor).\(patch)" }
}

/// The Claude Code hook events Tether installs, each with the first version that has it.
public enum ClaudeHookEvents {
    /// In the order they're written to settings.json. Minimums are from the changelog (docs/research.md §4.1).
    static let all: [(event: String, since: ClaudeVersion)] = [
        ("SessionStart", ClaudeVersion(1, 0, 62)),
        ("UserPromptSubmit", ClaudeVersion(1, 0, 54)),
        ("PreToolUse", ClaudeVersion(1, 0, 38)),
        ("PostToolUse", ClaudeVersion(1, 0, 38)),
        // No "added" line in the changelog; first mentioned in 2.1.119, so that's the safe minimum.
        ("PostToolUseFailure", ClaudeVersion(2, 1, 119)),
        ("PermissionRequest", ClaudeVersion(2, 0, 45)),
        ("Notification", ClaudeVersion(1, 0, 38)),
        ("Stop", ClaudeVersion(1, 0, 38)),
        ("StopFailure", ClaudeVersion(2, 1, 78)),
        ("Interrupt", ClaudeVersion(2, 1, 335)),
        ("SessionEnd", ClaudeVersion(1, 0, 85)),
    ]

    /// When the version can't be found, assume a 2.0.x install: older Claude Code versions ignore the whole
    /// settings file if it names an event they don't know (fixed in 2.1.101), so guessing high is the risky way.
    static let assumedVersion = ClaudeVersion(2, 0, 99)

    public static func events(for version: ClaudeVersion?) -> [String] {
        let version = version ?? assumedVersion
        return all.filter { $0.since <= version }.map(\.event)
    }
}
