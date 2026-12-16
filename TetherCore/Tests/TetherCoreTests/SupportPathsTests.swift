import Testing
@testable import TetherCore

@Suite struct SupportPathsTests {
    @Test("The socket lives in Application Support/Tether, matching the hook command")
    func socketPath() {
        // Expected value from CLAUDE.md decision 1 and ADR 0004.
        #expect(SupportPaths.socketPath(home: "/Users/test") == "/Users/test/Library/Application Support/Tether/tether.sock")
    }
}
