import Foundation
import Testing
@testable import TetherCore

@Suite struct ProcessLivenessTests {
    let liveness = KillProcessLiveness()

    @Test("Our own process is alive")
    func ownProcessAlive() {
        #expect(liveness.isAlive(pid: getpid()))
    }

    // kill(1, 0) fails with EPERM because launchd belongs to root. CLAUDE.md: EPERM means still alive.
    @Test("A process we may not signal (launchd, EPERM) still counts as alive")
    func epermIsAlive() {
        #expect(liveness.isAlive(pid: 1))
    }

    @Test("A process that has exited is dead")
    func exitedProcessDead() throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()  // reaps the child, so its PID no longer exists

        #expect(!liveness.isAlive(pid: process.processIdentifier))
    }
}
