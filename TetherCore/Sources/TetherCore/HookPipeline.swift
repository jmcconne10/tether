import Foundation
import os

/// Socket bytes → TetherEvent: decode the envelope, pick the adapter for its agent, normalize.
/// Returns nil (and logs at debug, never the payload) for anything Tether can't or won't use.
public struct HookPipeline: Sendable {
    private let adapters: [String: any AgentAdapter]
    private let now: @Sendable () -> Date
    private static let log = Logger(subsystem: "io.github.jmcconne10.tether", category: "pipeline")

    public init(adapters: [any AgentAdapter], now: @escaping @Sendable () -> Date = { Date() }) {
        self.adapters = Dictionary(adapters.map { ($0.agent, $0) }, uniquingKeysWith: { first, _ in first })
        self.now = now
    }

    /// The user's decision in the asking agent's own format, or nil if it has none.
    public func reply(_ decision: PermissionDecision, to event: TetherEvent) -> Data? {
        adapters[event.agent]?.reply(decision, to: event)
    }

    public func handle(_ data: Data) -> TetherEvent? {
        guard let envelope = try? Envelope.decode(data) else {
            Self.log.debug("Dropped \(data.count, privacy: .public) bytes that aren't a v1 envelope")
            return nil
        }
        guard envelope.payloadFormat == .native else {
            // Third-party TetherEvents ("tether" format) are planned with the public protocol (docs/protocol.md).
            Self.log.debug("Dropped a tether-format message; not supported yet")
            return nil
        }
        guard let adapter = adapters[envelope.agent] else {
            Self.log.debug("Dropped a message for unknown agent \(envelope.agent, privacy: .public)")
            return nil
        }
        return adapter.normalize(envelope, id: UUID(), now: now())
    }
}
