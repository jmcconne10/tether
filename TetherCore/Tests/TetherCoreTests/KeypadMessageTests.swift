import Foundation
import Testing
@testable import TetherCore

/// The messages in docs/protocol.md §5.
@MainActor
@Suite struct KeypadMessageTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }

    private func list(_ rows: [KeypadRow?], more: Int = 0) -> KeypadList { KeypadList(keys: rows, more: more) }

    /// The first session in the line, as plain values.
    private func first(_ list: KeypadList) throws -> [String: Any] {
        let message = try #require(try JSONSerialization.jsonObject(with: list.line(at: start)) as? [String: Any])
        return try #require((message["sessions"] as? [[String: Any]])?.first)
    }

    @Test("The list is one line in the documented format, with the key's number and the age at sending")
    func format() throws {
        let row = makeRow("claude-code:abc", state: .needsPermission, since: start)
        let line = String(decoding: list([nil, row], more: 2).line(at: start + 120.9), as: UTF8.self)
        #expect(try json(line) == json("""
            {"v":1,"type":"sessions","more":2,"sessions":[{"slot":1,"id":"claude-code:abc","name":"demo",
             "agent":"Claude Code","state":"permission","guess":false,"age":120}]}
            """))
        #expect(line.hasSuffix("\n"))
        #expect(line.filter { $0 == "\n" }.count == 1)
    }

    @Test("Each state has its own word, and a failure never includes the error text", arguments: [
        (SessionState.idle, "idle"), (.working, "working"), (.needsPermission, "permission"), (.needsInput, "input"),
        (.finished(error: nil), "finished"), (.finished(error: "secret detail"), "failed"),
    ])
    func states(state: SessionState, word: String) throws {
        let list = list([makeRow("a", state: state, since: start)])
        #expect(try first(list)["state"] as? String == word)
        #expect(!String(decoding: list.line(at: start), as: UTF8.self).contains("secret"))
    }

    @Test("A clock that moved back gives age 0, not a negative one")
    func clockMovedBack() throws {
        #expect(try first(list([makeRow("a", since: start + 50)]))["age"] as? Int == 0)
    }

    @Test("A long name is cut to 64 bytes without splitting a character")
    func longNames() throws {
        #expect(try first(list([makeRow("a", name: String(repeating: "x", count: 100), since: start)]))["name"] as? String
            == String(repeating: "x", count: 64))
        // "é" is 2 bytes here, so 1 + 31 × 2 = 63 bytes fit and the next one doesn't.
        #expect(try first(list([makeRow("a", name: "x" + String(repeating: "\u{e9}", count: 50), since: start)]))["name"]
            as? String == "x" + String(repeating: "\u{e9}", count: 31))
    }

    @Test("Nine of the longest names fit in the board's 8,192-byte line, even when every character is escaped")
    func fitsInALine() {
        let rows = (0..<9).map { _ in
            makeRow("antigravity:\(UUID())", name: String(repeating: "\u{1}", count: 255), agent: "Antigravity App",
                    state: .needsPermission, isGuess: true, since: .distantPast)
        }
        let size = list(rows, more: 100).line(at: start).count
        #expect(size > 3_000)  // the escaped names really are in there
        #expect(size <= 8_192)
    }

    @Test("A row has the session's project, state, guess and age, and a subagent shows on its root's key")
    func rowFromSession() {
        let store = SessionStore(liveness: FakeLiveness(), now: { [start] in start })
        store.apply(makeEvent(.turnStarted, session: "root", agent: "antigravity", at: start))
        store.apply(makeEvent(.attentionPermission, session: "child", agent: "antigravity", at: start + 5,
                              attention: .init(reason: .permission, confidence: .inferred), parent: "root"))
        #expect(store.sortedSessions.map { KeypadRow(session: $0, agent: "Antigravity IDE") } == [
            makeRow("antigravity:root", agent: "Antigravity IDE", state: .needsPermission, isGuess: true, since: start + 5),
        ])
    }

    @Test("The board's hello and taps are understood; unknown types, startup text and broken lines are ignored", arguments: [
        (#"{"v":1,"type":"hello","board":"fnk0104b","version":"0.1.0"}"#, KeypadMessage.hello),
        (#"{"v":1,"type":"open","id":"claude-code:abc","new":true}"# + "\r", .open(id: "claude-code:abc")),
        (#"{"v":1,"type":"open"}"#, nil),
        (#"{"v":1,"type":"battery","level":5}"#, nil),
        ("ESP-ROM:esp32s3-20210327", nil),
        (#"{"v":1,"type":"hel"#, nil),
        ("[1]", nil),
        ("", nil),
    ])
    func incoming(line: String, message: KeypadMessage?) {
        #expect(KeypadMessage(line: Data(line.utf8)) == message)
    }

    @Test("The app asks for hello with one line")
    func asksForHello() throws {
        let line = String(decoding: KeypadMessage.askForHello, as: UTF8.self)
        #expect(line.hasSuffix("}\n"))
        #expect(try json(line.isEmpty ? "null" : line) == json(#"{"v":1,"type":"hello"}"#))
    }
}
