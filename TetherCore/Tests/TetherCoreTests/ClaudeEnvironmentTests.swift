import Foundation
import Testing
@testable import TetherCore

@Suite struct ClaudeEnvironmentTests {
    @Test("The probe's marked lines are read and startup-file noise is ignored")
    func parsesProbe() {
        let output = "Welcome back!\nTETHER_CLAUDE=/Users/x/.local/bin/claude\nTETHER_CONFIG=/Users/x/.config/claude\n"
        #expect(ClaudeEnvironment.parseProbe(output) == .init(claudePath: "/Users/x/.local/bin/claude",
                                                              configDir: "/Users/x/.config/claude"))
    }

    @Test("Empty values mean not found")
    func emptyProbe() {
        #expect(ClaudeEnvironment.parseProbe("TETHER_CLAUDE=\nTETHER_CONFIG=\n") == .init())
        #expect(ClaudeEnvironment.parseProbe("") == .init())
    }

    @Test("The runner returns a program's output")
    func runnerReturnsOutput() async {
        #expect(await CommandRunner().run("/bin/echo", ["hello"], timeout: .seconds(3)) == "hello\n")
    }

    @Test("The runner gives up on a program that fails or runs too long")
    func runnerTimesOut() async {
        #expect(await CommandRunner().run("/usr/bin/false", [], timeout: .seconds(3)) == nil)
        let start = ContinuousClock.now
        #expect(await CommandRunner().run("/bin/sleep", ["10"], timeout: .milliseconds(300)) == nil)
        #expect(ContinuousClock.now - start < .seconds(2))
    }
}
