import Foundation
import Testing
@testable import TetherCore

/// `tether-hook <agent> --record` (M4): saves payloads to files so a new agent's hooks can be studied.
@Suite struct PayloadRecorderTests {
    static let now = Date(timeIntervalSince1970: 1_797_500_000.123)
    static let envelope = Data(#"{"v":1,"agent":"antigravity","payload":{"hookEventName":"Stop"}}"#.utf8)

    func tempFolder() -> String {
        FileManager.default.temporaryDirectory.appending(path: "rec-\(UUID().uuidString.prefix(8))").path
    }

    @Test("The event name comes from Antigravity's or Claude's field, and is made safe for a file name",
          arguments: [
              (#"{"hookEventName":"PreToolUse"}"#, "PreToolUse"),
              (#"{"hook_event_name":"Stop"}"#, "Stop"),
              (#"{"hookEventName":"../../etc"}"#, "etc"),
              (#"{"hookEventName":""}"#, "unknown"),
              (#"{"other":1}"#, "unknown"),
              (#"{"hookEventName":7}"#, "unknown"),
          ])
    func eventName(payload: String, expected: String) {
        #expect(PayloadRecorder.eventName(fromPayload: payload) == expected)
    }

    @Test("The file is <ms>-<hook pid>-<event>.json in a folder per agent, with recorded_at_ms first")
    func writesFile() throws {
        let root = tempFolder()
        PayloadRecorder.write(envelope: Self.envelope, payload: #"{"hookEventName":"Stop"}"#, agent: "antigravity",
                              hookPID: 4242, now: Self.now, root: root)

        let path = root + "/antigravity/1797500000123-4242-Stop.json"
        let text = try String(contentsOfFile: path, encoding: .utf8)
        #expect(text == #"{"recorded_at_ms":1797500000123,"v":1,"agent":"antigravity","payload":{"hookEventName":"Stop"}}"#)
        // Recordings hold prompts and tool output, so only the user can read them.
        let fileMode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        let folderMode = try FileManager.default.attributesOfItem(atPath: root + "/antigravity")[.posixPermissions] as? Int
        #expect(fileMode == 0o600)
        #expect(folderMode == 0o700)
    }

    @Test("An existing file is never overwritten")
    func neverOverwrites() throws {
        let root = tempFolder()
        for _ in 0..<2 {
            PayloadRecorder.write(envelope: Self.envelope, payload: #"{"hookEventName":"Stop"}"#,
                                  agent: "antigravity", hookPID: 1, now: Self.now, root: root)
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: root + "/antigravity")
        #expect(files == ["1797500000123-1-Stop.json"])
    }

    @Test("An unwritable folder fails silently")
    func unwritableFolder() {
        PayloadRecorder.write(envelope: Self.envelope, payload: "{}", agent: "antigravity", hookPID: 1,
                              now: Self.now, root: "/nonexistent-root/x")
    }
}

extension HookHelperTests {
    @Test("With --record the helper writes a file and never touches the socket, even when the app isn't running")
    func recordModeWritesFile() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "rec-\(UUID().uuidString.prefix(8))").path
        let sender = RecordingSender()
        let payload = Data(#"{"conversationId":"c1","hookEventName":"PreToolUse"}"#.utf8)
        HookHelper.run(arguments: ["tether-hook", "antigravity", "--record"], stdin: payload,
                       socketPath: "/nonexistent/tether.sock", hookPID: 900, parentPID: 800,
                       now: Self.receivedAt, inspector: FakeProcesses(Self.processes), sender: sender,
                       recordingsRoot: root)

        #expect(sender.sent.withLock { $0.isEmpty })
        let files = try FileManager.default.contentsOfDirectory(atPath: root + "/antigravity")
        try #require(files.count == 1)
        #expect(files[0].hasSuffix("-900-PreToolUse.json"))
        // The file is the normal envelope (plus recorded_at_ms), so the app's decoder can read it later.
        let envelope = try Envelope.decode(try Data(contentsOf: URL(filePath: root + "/antigravity/" + files[0])))
        #expect(envelope.agent == "antigravity")
        #expect(envelope.host?.processChain?.map(\.pid) == [800, 700, 600])
    }
}
