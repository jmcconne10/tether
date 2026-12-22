import Foundation
import Testing
@testable import TetherCore

/// Too-deep JSON used to overflow the stack and kill the helper or the app. These depths are past the limit but shallow
/// enough that a broken check fails the test instead of crashing the test run.
@Suite struct JSONNestingTests {
    static func nested(_ depth: Int) -> String {
        String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
    }

    @Test("Objects and arrays both count, siblings don't", arguments: [
        ("[[]]", 2), (#"{"a":{"b":[]}}"#, 3), ("[[],[],[]]", 2), ("[1]", 1),
    ])
    func countsLevels(json: String, depth: Int) {
        #expect(JSONNesting.exceeds(depth - 1, in: json.utf8))
        #expect(!JSONNesting.exceeds(depth, in: json.utf8))
    }

    @Test("Brackets inside strings don't count, even after an escaped quote")
    func ignoresStrings() {
        #expect(!JSONNesting.exceeds(1, in: #"["[[[", "\"[[[", "\\"]"#.utf8))
        #expect(JSONNesting.exceeds(1, in: #"["\\", []]"#.utf8))
    }

    @Test("The parser accepts the limit and refuses one level more")
    func parserLimit() {
        #expect((try? OrderedJSON.parse(Self.nested(128))) != nil)
        #expect((try? OrderedJSON.parse(Self.nested(129))) == nil)
    }

    @Test("The app accepts everything the helper sends, and drops deeper messages instead of crashing")
    func appLimit() {
        let pipeline = HookPipeline(adapters: [ClaudeCodeAdapter()])
        func handled(_ depth: Int) -> Bool {
            // The payload object and tool_input are two of the payload's levels.
            let payload = #"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"X","tool_input":{"a":\#(Self.nested(depth - 2))}}"#
            let data = HookHelper.envelope(agent: "claude-code", payload: Data(payload.utf8), host: HostInfo(), receivedAt: Date())
                ?? Data(#"{"v":1,"agent":"claude-code","payload":\#(payload)}"#.utf8)
            return pipeline.handle(data) != nil
        }
        #expect(handled(128))
        #expect(!handled(129))
    }
}
