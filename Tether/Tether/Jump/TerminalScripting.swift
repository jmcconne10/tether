import AppKit
import TetherCore

/// Finds and selects Terminal tabs by TTY with AppleScript, which needs the macOS Automation permission.
///
/// The scripts are fixed text run by `osascript`, off the main thread: `NSAppleScript` only works on the main thread and
/// would freeze the app while macOS shows its permission prompt. The TTY is passed as an argument, never as script code.
enum TerminalScripting {
    enum Outcome: Sendable, Equatable { case done(String), denied, failed }

    /// Selects the tab and brings its window to the front of Terminal. Asks for permission the first time.
    ///
    /// Windows are handled by id, never as a loop variable: that means "the 2nd window", and selecting a tab or raising a
    /// window reorders them, so the next line would hit a different window (seen 2026-12-19). The window is looked up
    /// again after selecting the tab, in case that changed its id too. `try` skips windows without tabs.
    private static let selectScript = """
        on windowID(wanted, onlySelected)
            tell application id "com.apple.Terminal"
                repeat with wid in (get id of every window)
                    try
                        if onlySelected then
                            if tty of selected tab of window id wid is wanted then return contents of wid
                        else
                            if (tty of every tab of window id wid) contains wanted then return contents of wid
                        end if
                    on error number n
                        if n is -1743 then error number n
                    end try
                end repeat
            end tell
            return missing value
        end windowID

        on run argv
            set wanted to item 1 of argv
            set wid to windowID(wanted, true)
            if wid is missing value then
                set wid to windowID(wanted, false)
                if wid is missing value then return "missing"
                tell application id "com.apple.Terminal"
                    set selected of (first tab of window id wid whose tty is wanted) to true
                end tell
                set wid to windowID(wanted, true)
                if wid is missing value then return "missing"
            end if
            tell application id "com.apple.Terminal"
                if miniaturized of window id wid then set miniaturized of window id wid to false
                if not (frontmost of window id wid) then set frontmost of window id wid to true
            end tell
            return "found"
        end run
        """

    private static let selectedTabScript = """
        tell application id "com.apple.Terminal" to get tty of selected tab of front window
        """

    static func select(tty: String) async -> Outcome {
        // No timeout: the user may take a while to answer the permission prompt.
        await run(selectScript, arguments: [tty], timeout: nil)
    }

    /// The TTY of the tab in front. Never prompts: nil unless Automation is already allowed.
    static func selectedTTY() async -> String? {
        guard await permission() == noErr,
              case .done(let tty) = await run(selectedTabScript, arguments: [], timeout: .seconds(1)) else { return nil }
        return tty
    }

    /// `noErr` when allowed, `errAEEventNotPermitted` when refused, other values when not asked yet or Terminal isn't
    /// running. Never prompts.
    @concurrent static func permission() async -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: JumpPlanner.terminalBundleID)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
    }

    @concurrent private static func run(_ script: String, arguments: [String], timeout: Duration?) async -> Outcome {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-e", script] + arguments
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice

        let status: Int32? = await withCheckedContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
                if let timeout {
                    Task {
                        try? await Task.sleep(for: timeout)
                        if process.isRunning { process.terminate() }
                    }
                }
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: nil)
            }
        }
        guard let status else { return .failed }
        // Both scripts print a few bytes at most, so reading after exit can't fill the pipe.
        func text(_ pipe: Pipe) -> String {
            String(decoding: (try? pipe.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if status == 0 { return .done(text(output)) }
        return text(errors).contains("-1743") ? .denied : .failed  // errAEEventNotPermitted
    }
}
