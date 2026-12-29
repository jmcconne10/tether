import AppKit
import Observation
import os
import TetherCore

/// Delivers alerts as sounds and notifications. What to deliver is decided by AlertPolicy (TetherCore, unit tested);
/// this gathers the context, plays, shows, and takes notifications back once a session stops needing the user.
@MainActor
@Observable
final class AlertController {
    private(set) var settings: AlertSettings
    /// Notifications are on in Tether but macOS won't show them, so the menu can say why.
    private(set) var notificationsBlocked = false

    @ObservationIgnored private var policy = AlertPolicy()
    @ObservationIgnored private let banners = BannerCenter()
    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let jumper: JumpController
    /// What each session's notification says, to notice when it's out of date.
    @ObservationIgnored private var shown: [SessionKey: SessionState] = [:]
    /// The last permission logged, so the regular check only logs changes.
    @ObservationIgnored private var lastPermission: String?
    @ObservationIgnored private var watchTask: Task<Void, Never>?

    private static let soundsKey = "playSounds"
    private static let notificationsKey = "showNotifications"
    private static let mutedAgentsKey = "mutedAgents"
    private static let log = Logger(subsystem: "io.github.jmcconne10.tether", category: "alerts")

    init(store: SessionStore, jumper: JumpController) {
        self.store = store
        self.jumper = jumper
        let defaults = UserDefaults.standard
        defaults.register(defaults: [Self.soundsKey: true, Self.notificationsKey: false])
        settings = AlertSettings(playSounds: defaults.bool(forKey: Self.soundsKey),
                                 showNotifications: defaults.bool(forKey: Self.notificationsKey),
                                 mutedAgents: Set(defaults.stringArray(forKey: Self.mutedAgentsKey) ?? []))
    }

    func start() {
        banners.onClick = { [weak self] id in
            // Not from `shown`: the session may have moved on since the notification appeared, and a click still means "go".
            guard let self, let key = store.sessions.keys.first(where: { $0.description == id }) else { return }
            jumper.jump(to: key)
        }
        banners.start()
        banners.removeAll()  // Sessions aren't kept across launches, so any left over are stale.
        // Sessions change in several places (events, clicks, cleanup), so watch the store rather than each of them.
        watchTask = Task { [weak self, store] in
            for await _ in Observations({ store.sessions }) { self?.removeOutdated() }
        }
        Task { await refreshPermission() }
    }

    func deliver(_ alerts: [AttentionAlert]) {
        for alert in alerts {
            // Only a session in the frontmost Terminal or iTerm2 needs the slower question of which tab is selected.
            let front = NSWorkspace.shared.frontmostApplication
            if let front, let terminal = front.bundleIdentifier.flatMap(ScriptableTerminal.init(bundleID:)),
               alert.session.hostChain.contains(front.processIdentifier) {
                Task {
                    let tty = await TerminalScripting.selectedTTY(in: terminal)
                    // The user may have answered while the terminal was being asked.
                    guard store.sortedSessions.contains(where: {
                        $0.key == alert.session.key && $0.state == alert.session.state
                    }) else { return }
                    deliver(alert, selectedTTY: tty)
                }
            } else {
                deliver(alert, selectedTTY: nil)
            }
        }
    }

    private func deliver(_ alert: AttentionAlert, selectedTTY: String?) {
        let context = AlertContext(frontmostPID: UserPresence.frontmostPID,
                                   secondsSinceInput: UserPresence.secondsSinceInput, now: .now,
                                   selectedTTY: selectedTTY)
        let decision = policy.decide(alert, settings: settings, context: context)
        let session = alert.session
        Self.log.debug("""
            \(session.key.agent, privacy: .public) urgency \(session.state.urgency) \
            guess \(session.attentionIsInferred): sound \(decision.sound), notification \(decision.notification)
            """)
        if decision.sound { Self.play(for: session) }
        if decision.notification { show(session) }
    }

    // MARK: Settings

    func setPlaySounds(_ on: Bool) {
        settings.playSounds = on
        UserDefaults.standard.set(on, forKey: Self.soundsKey)
    }

    /// Turning notifications on is the only thing that makes macOS ask for permission.
    func setShowNotifications(_ on: Bool) {
        settings.showNotifications = on
        UserDefaults.standard.set(on, forKey: Self.notificationsKey)
        removeOutdated()
        Task {
            if on { _ = await banners.requestPermission() }
            await refreshPermission()
        }
    }

    func setAlerts(_ on: Bool, forAgent agent: String) {
        if on { settings.mutedAgents.remove(agent) } else { settings.mutedAgents.insert(agent) }
        UserDefaults.standard.set(settings.mutedAgents.sorted(), forKey: Self.mutedAgentsKey)
        removeOutdated()
    }

    /// The user can change the permission in System Settings at any time, and macOS doesn't tell the app.
    func refreshPermission() async {
        let permission = await banners.permission()
        if permission.summary != lastPermission {
            lastPermission = permission.summary
            Self.log.debug("macOS notifications: \(permission.summary, privacy: .public)")
        }
        let blocked = settings.showNotifications && permission.blocked
        if notificationsBlocked != blocked { notificationsBlocked = blocked }
    }

    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")
        else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Delivery

    private static func play(for session: Session) {
        let (name, volume): (String, Float) = switch session.state {
        case .finished(error: nil): ("Glass", 1)
        case .finished: ("Basso", 1)
        // A guess is softer, like its dimmed color in the notch.
        default: ("Ping", session.attentionIsInferred ? 0.35 : 1)
        }
        guard let sound = NSSound(named: name) else { return }
        sound.stop()  // play() does nothing while the same sound is still playing
        sound.volume = volume
        sound.play()
    }

    private func show(_ session: Session) {
        let key = session.key
        shown[key] = session.state
        // Not `title`: for a failure it holds the agent's error text, which doesn't belong on a locked screen.
        let state = if case .finished(error: .some) = session.state { "Failed" } else { session.title }
        Task {
            do {
                try await banners.show(id: key.description, title: session.projectName,
                                       body: "\(state) · \(session.agentLabel)")
            } catch {
                Self.log.debug("notification not shown: \(error.localizedDescription, privacy: .public)")
            }
            // It may have been dealt with while macOS was adding the notification.
            if shown[key] == nil { banners.remove(ids: [key.description]) }
        }
    }

    /// Takes back notifications whose session has moved on, was seen or is gone, or whose alerts were turned off.
    private func removeOutdated() {
        guard !shown.isEmpty else { return }
        let current = Dictionary(uniqueKeysWithValues: store.sortedSessions.map { ($0.key, $0.state) })
        let outdated = shown.filter { key, state in
            current[key] != state || !settings.showNotifications || settings.mutedAgents.contains(key.agent)
        }.map(\.key)
        for key in outdated { shown[key] = nil }
        if !outdated.isEmpty { banners.remove(ids: outdated.map(\.description)) }
    }
}
