import Foundation
import Testing
@testable import TetherCore

// Field names come from the TetherEvent v1 schema in docs/protocol.md §2, written out by hand.
@Suite struct TetherEventTests {
    static let fullJSON = """
    {"v":1,"id":"00000000-0000-4000-8000-000000000001","time":"2026-12-17T20:19:03Z",
     "agent":"claude-code","product":"claude-cli",
     "session":{"id":"s1","parent_id":"p1","subagent_id":"a1","cwd":"/Users/dev/projects/demo",
                "workspace_paths":["/Users/dev/projects/demo"],"transcript_path":"/Users/dev/t.jsonl",
                "title":"Demo","interactive":false},
     "kind":"turn.finished",
     "tool":{"name":"Bash","id":"toolu_1","summary":"ls","error":"Exit code 1"},
     "attention":{"reason":"idle","message":"Claude is waiting for your input","confidence":"reported"},
     "outcome":{"reason":"stop","error":"boom","background_work":true},
     "host":{"hook_pid":300,"process_chain":[{"pid":100,"name":"claude","bundle_id":"com.example"}]},
     "raw":{"hook_event_name":"Stop"}}
    """

    static let fullEvent = TetherEvent(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
        time: Date(timeIntervalSince1970: 1_797_538_743),
        agent: "claude-code",
        product: "claude-cli",
        session: .init(id: "s1", parentID: "p1", subagentID: "a1", cwd: "/Users/dev/projects/demo",
                       workspacePaths: ["/Users/dev/projects/demo"], transcriptPath: "/Users/dev/t.jsonl",
                       title: "Demo", interactive: false),
        kind: .turnFinished,
        tool: .init(name: "Bash", id: "toolu_1", summary: "ls", error: "Exit code 1"),
        attention: .init(reason: .idle, message: "Claude is waiting for your input", confidence: .reported),
        outcome: .init(reason: "stop", error: "boom", backgroundWork: true),
        host: HostInfo(hookPID: 300, processChain: [ProcessChainEntry(pid: 100, name: "claude", bundleID: "com.example")]),
        raw: .object(["hook_event_name": .string("Stop")])
    )

    @Test("Decodes every field of a schema-shaped event")
    func decodesFullEvent() throws {
        let event = try TetherEvent.decode(Data(Self.fullJSON.utf8))

        #expect(event == Self.fullEvent)
    }

    @Test("Encodes back to the schema's field names and values")
    func encodesFullEvent() throws {
        let encoded = try JSONDecoder().decode(JSONValue.self, from: try Self.fullEvent.encoded())
        let expected = try JSONDecoder().decode(JSONValue.self, from: Data(Self.fullJSON.utf8))

        #expect(encoded == expected)
    }

    @Test("A minimal event encodes only the required fields, with no nulls")
    func minimalEventOmitsOptionals() throws {
        let event = TetherEvent(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
                                time: Date(timeIntervalSince1970: 1_797_538_743), agent: "claude-code",
                                session: .init(id: "s1"), kind: .sessionStarted)

        let encoded = try JSONDecoder().decode(JSONValue.self, from: try event.encoded())

        #expect(encoded == .object([
            "v": .number(1),
            "id": .string("00000000-0000-4000-8000-000000000002"),
            "time": .string("2026-12-17T20:19:03Z"),
            "agent": .string("claude-code"),
            "session": .object(["id": .string("s1")]),
            "kind": .string("session.started"),
        ]))
    }

    @Test("An unknown kind is rejected")
    func unknownKindRejected() {
        let json = #"{"v":1,"id":"00000000-0000-4000-8000-000000000001","time":"2026-12-17T20:19:03Z","agent":"x","session":{"id":"s1"},"kind":"turn.exploded"}"#

        #expect(throws: DecodingError.self) { try TetherEvent.decode(Data(json.utf8)) }
    }
}
