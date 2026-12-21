import Testing
@testable import TetherCore

/// M10 plan, key decisions 10 and 12: a second copy touches nothing, and a copy run from the DMG installs no hooks.
@Suite struct LaunchGateTests {
    private func decide(path: String = "/Applications/Tether.app", readOnly: Bool = false,
                        alreadyRunning: Bool = false) -> LaunchGate.Decision {
        LaunchGate.decide(bundlePath: path, volumeIsReadOnly: readOnly, anotherCopyIsRunning: alreadyRunning)
    }

    @Test("A copy in Applications runs normally")
    func applications() {
        #expect(decide() == .run)
    }

    @Test("A copy on another writable disk runs normally: some people keep apps on an external drive")
    func externalDrive() {
        #expect(decide(path: "/Volumes/External/Applications/Tether.app") == .run)
    }

    @Test("A copy inside the mounted DMG (read-only) must be moved before it touches hooks")
    func mountedDMG() {
        #expect(decide(path: "/Volumes/Tether/Tether.app", readOnly: true) == .moveToApplications)
    }

    @Test("A translocated copy must be moved, even though its random mount point looks writable to path checks")
    func translocated() {
        let path = "/private/var/folders/5d/x/T/AppTranslocation/0B1C2D3E-1111-2222-3333-444455556666/d/Tether.app"
        #expect(decide(path: path) == .moveToApplications)
    }

    @Test("A second copy quits before anything else, wherever it is")
    func secondCopy() {
        #expect(decide(alreadyRunning: true) == .quitAlreadyRunning)
        #expect(decide(path: "/Volumes/Tether/Tether.app", readOnly: true, alreadyRunning: true) == .quitAlreadyRunning)
    }

    @Test("Only a running copy may touch hooks")
    func mayTouchHooks() {
        #expect(LaunchGate.Decision.run.mayTouchHooks)
        #expect(!LaunchGate.Decision.moveToApplications.mayTouchHooks)
        #expect(!LaunchGate.Decision.quitAlreadyRunning.mayTouchHooks)
    }
}
