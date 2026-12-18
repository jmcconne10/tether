import Foundation

/// Where Tether keeps its files (ADR 0004): ~/Library/Application Support/Tether/
public enum SupportPaths {
    /// The socket hooks connect to. Must match the path in the hook command (`$HOME/Library/...`).
    public static func socketPath(home: String = NSHomeDirectory()) -> String {
        supportFolder(home: home) + "/tether.sock"
    }

    /// Where `tether-hook <agent> --record` saves payloads, one subfolder per agent. Local only, never committed.
    public static func recordingsFolder(home: String = NSHomeDirectory()) -> String {
        supportFolder(home: home) + "/recordings"
    }

    /// Holds the socket, config backups and install-state.json.
    public static func supportFolder(home: String = NSHomeDirectory()) -> String {
        home + "/Library/Application Support/Tether"
    }
}
