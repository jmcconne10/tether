import Foundation

/// Terminal apps that can be asked, with AppleScript, which tab or pane has a TTY.
public enum ScriptableTerminal: String, Sendable, CaseIterable {
    case terminal = "com.apple.Terminal"
    case iTerm2 = "com.googlecode.iterm2"

    public var bundleID: String { rawValue }

    public init?(bundleID: String) {
        self.init(rawValue: bundleID)
    }
}

/// Where a click on a session goes: an app to bring forward, and how to land on the right tab or window in it.
/// If the refinement fails, the app still comes forward.
public struct JumpPlan: Sendable, Equatable {
    public enum Refinement: Sendable, Equatable {
        /// Select the tab (in iTerm2, the split pane) with this TTY. Needs the macOS Automation permission for that app.
        case terminalTab(ScriptableTerminal, tty: String)
        /// Ask the editor to open this folder, which focuses the window that already has it.
        case projectFolder(path: String)
    }

    public var appPID: Int32
    public var refinement: Refinement?

    public init(appPID: Int32, refinement: Refinement?) {
        self.appPID = appPID
        self.refinement = refinement
    }
}

/// Decides how to jump to a session (M8 plan decisions 1-4). Looking up apps and files is injected, so every rule is
/// unit tested; the app carries the plan out.
public enum JumpPlanner {
    /// Editors that focus an existing window when asked to open the folder it shows.
    private static let folderEditors: Set<String> = ["com.microsoft.VSCode", "com.google.antigravity-ide"]

    /// `bundleIDOfApp` returns nil for a process that isn't a running app with a user interface.
    public static func plan(for session: Session, bundleIDOfApp: (Int32) -> String?,
                            isRepositoryRoot: (String) -> Bool) -> JumpPlan? {
        // The outermost app: an editor's helper processes can look like apps too.
        for pid in session.hostChain.reversed() {
            guard let bundleID = bundleIDOfApp(pid) else { continue }
            return JumpPlan(appPID: pid, refinement: refinement(for: session, in: bundleID, isRepositoryRoot))
        }
        return nil
    }

    private static func refinement(for session: Session, in bundleID: String,
                                   _ isRepositoryRoot: (String) -> Bool) -> JumpPlan.Refinement? {
        if let terminal = ScriptableTerminal(bundleID: bundleID) {
            return session.tty.flatMap { isTerminalDevice($0) ? .terminalTab(terminal, tty: $0) : nil }
        }
        // Never the cwd: the agent can move into a subfolder, and opening a folder no window shows opens a new window.
        guard folderEditors.contains(bundleID), let folders = session.workspacePaths, folders.count == 1,
              let folder = folders.first, folder.hasPrefix("/") else { return nil }
        // Without a TTY the agent runs in the editor's own panel, in the window's folder. In the editor's terminal the
        // folder is only where the agent was launched (checked 2026-12-19), so trust it only if it's a repository root.
        guard session.tty == nil || isRepositoryRoot(folder) else { return nil }
        return .projectFolder(path: folder)
    }

    private static func isTerminalDevice(_ tty: String) -> Bool {
        tty.wholeMatch(of: /\/dev\/ttys[0-9]+/) != nil
    }
}
