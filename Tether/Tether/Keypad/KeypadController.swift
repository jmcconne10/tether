import Foundation
import Observation
import TetherCore

/// The "Show on Desk Keypad" setting (off by default), and the link that keeps the keypad up to date while it's on.
/// Off, Tether neither opens a USB device nor looks for one.
@MainActor
@Observable
final class KeypadController {
    private(set) var isEnabled: Bool
    private(set) var status = KeypadStatus.notFound

    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private var link: KeypadLink?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    /// Tells a status from the current link apart from a late one from a link that was just stopped.
    @ObservationIgnored private var generation = 0

    private static let key = "showOnKeypad"

    init(store: SessionStore) {
        self.store = store
        UserDefaults.standard.register(defaults: [Self.key: false])
        isEnabled = UserDefaults.standard.bool(forKey: Self.key)
    }

    func start() {
        if isEnabled { connect() }
    }

    func setEnabled(_ on: Bool) {
        guard on != isEnabled else { return }
        isEnabled = on
        UserDefaults.standard.set(on, forKey: Self.key)
        if on { connect() } else { disconnect() }
    }

    private func connect() {
        status = .notFound
        generation += 1
        let generation = self.generation
        let link = KeypadLink(find: { KeypadFinder.devices() }, onStatus: { [weak self] status in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == generation else { return }
                    self.status = status
                }
            }
        })
        self.link = link
        watchTask = Task { [store] in
            var slots = KeypadSlots()
            // Keys are assigned even while the board is unplugged, so they're the same when it's back.
            for await rows in Observations({ store.sortedSessions.map { KeypadRow(session: $0, agent: $0.agentLabel) } }) {
                link.show(slots.place(rows))
            }
        }
        link.start()
    }

    private func disconnect() {
        generation += 1
        watchTask?.cancel()
        watchTask = nil
        link?.stop()
        link = nil
    }
}
