import Foundation
@testable import TetherCore

/// Builds TetherEvents for state-machine and store tests, with sensible defaults.
func makeEvent(_ kind: TetherEvent.Kind, session: String = "s1", agent: String = "claude-code",
               at time: Date = Date(timeIntervalSince1970: 1_000), cwd: String? = "/Users/dev/projects/demo",
               agentPID: Int32? = nil, attention: TetherEvent.Attention? = nil,
               outcome: TetherEvent.Outcome? = nil, tool: TetherEvent.Tool? = nil,
               parent: String? = nil,
               request: TetherEvent.Request? = nil, toolInput: JSONValue? = nil) -> TetherEvent {
    TetherEvent(
        id: UUID(), time: time, agent: agent,
        session: .init(id: session, parentID: parent, cwd: cwd),
        kind: kind, tool: tool, attention: attention, outcome: outcome,
        request: request, toolInput: toolInput,
        host: agentPID.map { HostInfo(hookPID: 1, processChain: [ProcessChainEntry(pid: $0, name: "claude")]) }
    )
}
