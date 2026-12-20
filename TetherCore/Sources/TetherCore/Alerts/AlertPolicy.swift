import Foundation

/// The user's alert choices (the Alerts menu).
public struct AlertSettings: Sendable, Equatable {
    public var playSounds: Bool
    public var showNotifications: Bool
    /// Agents whose sounds and notifications are off. The notch and menu still show their sessions.
    public var mutedAgents: Set<String>

    public init(playSounds: Bool = true, showNotifications: Bool = false, mutedAgents: Set<String> = []) {
        self.playSounds = playSounds
        self.showNotifications = showNotifications
        self.mutedAgents = mutedAgents
    }
}

/// What the user is doing at the moment of an alert.
public struct AlertContext: Sendable, Equatable {
    public var frontmostPID: Int32?
    public var secondsSinceInput: TimeInterval
    public var now: Date
    /// The TTY of the selected tab, when the frontmost app is a terminal Tether is allowed to ask. nil when unknown.
    public var selectedTTY: String?

    public init(frontmostPID: Int32?, secondsSinceInput: TimeInterval, now: Date, selectedTTY: String? = nil) {
        self.frontmostPID = frontmostPID
        self.secondsSinceInput = secondsSinceInput
        self.now = now
        self.selectedTTY = selectedTTY
    }
}

public struct AlertDecision: Sendable, Equatable {
    public var sound: Bool
    public var notification: Bool

    public init(sound: Bool, notification: Bool) {
        self.sound = sound
        self.notification = notification
    }

    public static let silent = AlertDecision(sound: false, notification: false)
}

/// Decides how to deliver an alert (M7 plan decisions 2-6). The app only gathers the context and obeys.
public struct AlertPolicy: Sendable {
    /// No input for this long means the user has walked away, even with the session's app in front.
    static let awayAfter: TimeInterval = 60
    /// Several agents finishing together make one sound, not a pile-up.
    static let soundInterval: TimeInterval = 2

    private var lastSound: (date: Date, urgency: Int)?

    public init() {}

    public mutating func decide(_ alert: AttentionAlert, settings: AlertSettings, context: AlertContext) -> AlertDecision {
        guard !settings.mutedAgents.contains(alert.session.key.agent), !Self.isLooking(at: alert.session, context)
        else { return .silent }
        let sound = settings.playSounds && allowsSound(urgency: alert.session.state.urgency, at: context.now)
        if sound { lastSound = (context.now, alert.session.state.urgency) }
        return AlertDecision(sound: sound, notification: settings.showNotifications)
    }

    /// Soon after a sound, only something more urgent is worth another one.
    private func allowsSound(urgency: Int, at now: Date) -> Bool {
        guard let lastSound, now.timeIntervalSince(lastSound.date) < Self.soundInterval else { return true }
        return urgency > lastSound.urgency
    }

    /// The session's app is in front and the user is there. Where the selected tab is known (Terminal, M8 decision 7)
    /// it must be the session's too; otherwise tabs and windows can't be told apart, so stay quiet. An unknown host counts as not looking, so the alert is heard rather than lost.
    private static func isLooking(at session: Session, _ context: AlertContext) -> Bool {
        guard let frontmost = context.frontmostPID, context.secondsSinceInput < awayAfter else { return false }
        guard session.hostChain.contains(frontmost) else { return false }
        guard let selected = context.selectedTTY, let tty = session.tty else { return true }
        return selected == tty
    }
}
