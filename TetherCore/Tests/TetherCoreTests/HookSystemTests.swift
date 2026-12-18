import Darwin
import Foundation
import Testing
@testable import TetherCore

/// The helper's real process and socket implementations, checked against the running test process and a real
/// listener on a temporary socket.
@Suite struct HookSystemTests {
    @Test("The inspector sees this process's parent, name and arguments")
    func inspectsOwnProcess() throws {
        let me = try #require(DarwinProcessInspector().snapshot(pid: getpid()))
        #expect(me.pid == getpid())
        #expect(me.parentPID == getppid())
        #expect(me.name == (CommandLine.arguments[0] as NSString).lastPathComponent)
        #expect(me.arguments == CommandLine.arguments)
    }

    @Test("The inspector returns nil for a process that doesn't exist")
    func missingProcess() {
        #expect(DarwinProcessInspector().snapshot(pid: Int32.max) == nil)
    }

    @Test("The sender delivers the bytes to a listening socket")
    func senderDelivers() async throws {
        let path = makeSocketPath()
        defer { removeFolder(of: path) }
        let inbox = Inbox()
        let listener = SocketListener(path: path) { inbox.add($0) }
        try listener.start()
        defer { listener.stop() }

        UnixSocketSender().send(Data(#"{"hello":1}"#.utf8), toSocketAt: path)
        #expect(await inbox.wait(for: 1) == [#"{"hello":1}"#])
    }

    @Test("The sender returns at once when nothing is listening")
    func senderWithoutListener() throws {
        let path = makeSocketPath()
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { removeFolder(of: path) }
        FileManager.default.createFile(atPath: path, contents: nil)  // a stale file, not a socket

        let start = ContinuousClock.now
        UnixSocketSender().send(Data("{}".utf8), toSocketAt: path)
        #expect(ContinuousClock.now - start < .milliseconds(500))
    }
}
