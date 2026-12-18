import Foundation
import Testing
@testable import TetherCore

@Suite struct HookPipelineTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var pipeline: HookPipeline {
        let now = self.now
        return HookPipeline(adapters: [ClaudeCodeAdapter()], now: { now })
    }

    /// Wraps a fixture the way scripts/dev-hook.sh does.
    func envelopeBytes(agent: String = "claude-code", format: String? = nil, fixture: String) throws -> Data {
        let payload = String(decoding: try Fixture.data("claude-code", fixture), as: UTF8.self)
        let formatField = format.map { #""payload_format":"\#($0)","# } ?? ""
        return Data("""
        {"v":1,"agent":"\(agent)",\(formatField)"received_at":"2026-12-17T20:19:03Z",
         "host":{"hook_pid":300,"process_chain":[{"pid":200,"name":"zsh"},{"pid":100,"name":"claude"}]},
         "payload":\(payload)}
        """.utf8)
    }

    @Test("An envelope from the hook script becomes a TetherEvent with the agent's PID")
    func envelopeToEvent() throws {
        let event = try #require(pipeline.handle(try envelopeBytes(fixture: "Stop")))

        #expect(event.kind == .turnFinished)
        #expect(event.agent == "claude-code")
        #expect(event.session.id == "00000000-0000-4000-8000-000000000001")
        #expect(event.time == Date(timeIntervalSince1970: 1_797_538_743))
        #expect(event.host?.agentPID == 100)
    }

    @Test("Drops messages for agents without an adapter")
    func unknownAgentDropped() throws {
        #expect(pipeline.handle(try envelopeBytes(agent: "some-new-agent", fixture: "Stop")) == nil)
    }

    // docs/protocol.md: "tether"-format payloads aren't implemented yet, so they must not reach an adapter.
    @Test("Drops tether-format payloads for now")
    func tetherFormatDropped() throws {
        #expect(pipeline.handle(try envelopeBytes(format: "tether", fixture: "Stop")) == nil)
    }

    @Test("Drops bytes that aren't JSON")
    func junkDropped() {
        #expect(pipeline.handle(Data("hello from nc".utf8)) == nil)
    }

    @Test("A bare payload (the README's nc test) gets the current time and no host")
    func barePayload() throws {
        let event = try #require(pipeline.handle(try Fixture.data("claude-code", "Stop")))

        #expect(event.time == now)
        #expect(event.host == nil)
    }
}
