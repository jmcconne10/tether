import Foundation

/// Keeps the connections of hooks that wait for the user's answer, and answers them (M9, docs/protocol.md §3).
///
/// The store says which requests are open; this holds one connection for each. Whenever a request leaves the store for any
/// reason (answered in the terminal, session gone, timeout), its hook is let go, so the two can't drift apart.
@MainActor
public final class PermissionReplies {
    /// How long Tether keeps a request before leaving it to the agent's own prompt. Shorter than the helper's wait
    /// (`HookHelper.replyTimeout`) by more than the app's 15 s between sweeps.
    public static let timeout: TimeInterval = 570

    private let store: SessionStore
    private let now: @Sendable () -> Date
    private let render: @Sendable (PermissionDecision, TetherEvent) -> Data?
    private var waiting: [UUID: (event: TetherEvent, connection: HookConnection, expiresAt: Date)] = [:]

    /// `render` turns a decision into the agent's own format (`HookPipeline.reply`).
    public init(store: SessionStore, now: @escaping @Sendable () -> Date = { Date() },
                render: @escaping @Sendable (PermissionDecision, TetherEvent) -> Data?) {
        self.store = store
        self.now = now
        self.render = render
    }

    /// Applies an event to the store. With no connection to answer on (nil, or its hook was already let go), a permission
    /// request still alerts but can't be answered in Tether.
    @discardableResult
    public func apply(_ event: TetherEvent, connection: HookConnection?) -> [AttentionAlert] {
        var event = event
        defer { releaseClosed() }
        guard let request = event.request, let connection, connection.claim() else {
            event.request = nil
            return store.apply(event)
        }
        let expiresAt = now().addingTimeInterval(Self.timeout)
        event.request?.expiresAt = expiresAt
        waiting[request.id] = (event, connection, expiresAt)
        connection.onClose { [weak self] in
            Task { @MainActor in self?.hookWentAway(request.id) }
        }
        return store.apply(event)
    }

    public func answer(_ id: UUID, with decision: PermissionDecision) {
        guard let request = waiting[id], let data = render(decision, request.event) else { return }
        waiting[id] = nil
        request.connection.reply(data)
        store.answerRequest(id)
    }

    /// Lets go of requests that have waited long enough or whose session is gone. The app calls this after the store's sweep.
    public func sweep() {
        let date = now()
        for (id, request) in waiting where request.expiresAt <= date { store.closeRequest(id) }
        releaseClosed()
    }

    /// Lets every hook go, e.g. when the user turns the feature off.
    public func releaseAll() {
        for id in waiting.keys { store.closeRequest(id) }
        releaseClosed()
    }

    private func hookWentAway(_ id: UUID) {
        guard waiting.removeValue(forKey: id) != nil else { return }
        store.closeRequest(id)
    }

    private func releaseClosed() {
        guard !waiting.isEmpty else { return }
        let open = store.openRequestIDs
        for (id, request) in waiting where !open.contains(id) {
            waiting[id] = nil
            request.connection.release()
        }
    }
}
