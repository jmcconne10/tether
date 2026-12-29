import Foundation
import Testing
@testable import TetherCore

/// Where a click on a session goes (M8 plan decisions 1-4).
@Suite struct JumpPlannerTests {
    /// Process chain of an agent (200) in a shell (300), with the app (100) outermost.
    func session(agent: String = "claude-code", tty: String? = nil, workspaces: [String]? = nil,
                 cwd: String? = "/Users/dev/projects/demo/sub", chain: [Int32]? = [300, 200, 100]) -> Session {
        var event = makeEvent(.turnFinished, agent: agent, cwd: cwd)
        event.session.workspacePaths = workspaces
        event.host = chain.map { HostInfo(processChain: $0.map { .init(pid: $0, name: "p\($0)") }, tty: tty) }
        return Session(first: event)
    }

    func plan(_ session: Session, bundleID: String, repositories: Set<String> = []) -> JumpPlan? {
        JumpPlanner.plan(for: session, bundleIDOfApp: { $0 == 100 ? bundleID : nil },
                         isRepositoryRoot: { repositories.contains($0) })
    }

    @Test("The host app is the outermost ancestor that macOS knows as an app")
    func outermostApp() {
        let apps: [Int32: String] = [200: "com.example.inner", 100: "com.example.outer"]
        let plan = JumpPlanner.plan(for: session(), bundleIDOfApp: { apps[$0] }, isRepositoryRoot: { _ in false })
        #expect(plan == JumpPlan(appPID: 100, refinement: nil))
    }

    @Test("No plan when the host is unknown or its app is gone")
    func noHost() {
        #expect(plan(session(chain: nil), bundleID: "com.apple.Terminal") == nil)
        #expect(JumpPlanner.plan(for: session(), bundleIDOfApp: { _ in nil }, isRepositoryRoot: { _ in true }) == nil)
    }

    @Test("Terminal and iTerm2 select the tab or pane by TTY, but only for something that looks like one", arguments: [
        ("com.apple.Terminal", ScriptableTerminal.terminal),
        ("com.googlecode.iterm2", .iTerm2),
    ], [
        ("/dev/ttys004", true),
        ("/dev/ttys012", true),
        (nil, false),
        ("/dev/ttys004\" & quit", false),
        ("/dev/console", false),
    ] as [(String?, Bool)])
    func terminalTab(app: (bundleID: String, terminal: ScriptableTerminal), tty: (path: String?, valid: Bool)) {
        let expected = tty.valid ? tty.path.map { JumpPlan.Refinement.terminalTab(app.terminal, tty: $0) } : nil
        #expect(plan(session(tty: tty.path), bundleID: app.bundleID) == JumpPlan(appPID: 100, refinement: expected))
    }

    @Test("Other terminals only come forward, even when the TTY is known")
    func otherTerminals() {
        #expect(plan(session(tty: "/dev/ttys004"), bundleID: "com.mitchellh.ghostty")
                == JumpPlan(appPID: 100, refinement: nil))
    }

    @Test("An editor's own panel (no TTY) runs in the window's folder, so open that, never the cwd", arguments: [
        ("com.microsoft.VSCode", ["/w/demo"], JumpPlan.Refinement?.some(.projectFolder(path: "/w/demo"))),
        ("com.google.antigravity-ide", ["/w/demo"], .projectFolder(path: "/w/demo")),
        ("com.microsoft.VSCode", nil, nil),                     // root unknown: only bring the app forward
        ("com.microsoft.VSCode", ["/w/a", "/w/b"], nil),        // a multi-root window isn't any one folder
        ("com.microsoft.VSCode", ["relative"], nil),
        ("com.google.antigravity", ["/w/demo"], nil),           // the App has no folder windows
        ("com.mitchellh.ghostty", ["/w/demo"], nil),
    ] as [(String, [String]?, JumpPlan.Refinement?)])
    func editorPanel(bundleID: String, workspaces: [String]?, expected: JumpPlan.Refinement?) {
        #expect(plan(session(workspaces: workspaces), bundleID: bundleID) == JumpPlan(appPID: 100, refinement: expected))
    }

    @Test("In an editor's terminal the launch folder may be a subfolder, so open it only if it's a repository root")
    func editorTerminal() {
        let session = session(tty: "/dev/ttys004", workspaces: ["/w/demo"])
        #expect(plan(session, bundleID: "com.microsoft.VSCode")?.refinement == nil)
        #expect(plan(session, bundleID: "com.microsoft.VSCode", repositories: ["/w/demo"])?.refinement
                == .projectFolder(path: "/w/demo"))
    }

    @Test("Later events without host or folder details keep the earlier ones")
    func keepsHostDetails() {
        let later = session(tty: "/dev/ttys004", workspaces: ["/w/demo"]).applying(makeEvent(.turnStarted))
        #expect(later.hostChain == [300, 200, 100])
        #expect(later.tty == "/dev/ttys004")
        #expect(later.workspacePaths == ["/w/demo"])
    }
}
