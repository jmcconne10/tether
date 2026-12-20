import Foundation
import Testing
@testable import TetherCore

/// How an alert is delivered, given the settings and what the user is doing (M7 plan decisions 2-6).
@Suite struct AlertPolicyTests {
    static let start = Date(timeIntervalSince1970: 1_000)
    let everything = AlertSettings(playSounds: true, showNotifications: true)

    /// An alert from an agent (pid 200) running in a terminal app (pid 100).
    func alert(_ kind: TetherEvent.Kind = .turnFinished, agent: String = "claude-code",
               knownHost: Bool = true) -> AttentionAlert {
        var event = makeEvent(kind, agent: agent)
        if knownHost {
            event.host = HostInfo(processChain: [.init(pid: 300, name: "sh"), .init(pid: 200, name: "claude"),
                                                 .init(pid: 100, name: "Terminal")])
        }
        return AttentionAlert(session: Session(first: event))
    }

    func context(frontmost: Int32? = 999, idle: TimeInterval = 0, after seconds: TimeInterval = 0) -> AlertContext {
        AlertContext(frontmostPID: frontmost, secondsSinceInput: idle, now: Self.start.addingTimeInterval(seconds))
    }

    @Test("Silent only while the session's own app is in front and the user is at the Mac", arguments: [
        (100, 0, true, false),    // its terminal is in front
        (100, 59, true, false),   // still at the Mac
        (100, 60, true, true),    // walked away
        (999, 0, true, true),     // another app is in front
        (nil, 0, true, true),     // macOS names no frontmost app
        (100, 0, false, true),    // where the session runs is unknown
    ] as [(Int32?, TimeInterval, Bool, Bool)])
    func lookingAtIt(frontmost: Int32?, idle: TimeInterval, knownHost: Bool, delivered: Bool) {
        var policy = AlertPolicy()
        let decision = policy.decide(alert(knownHost: knownHost), settings: everything,
                                     context: context(frontmost: frontmost, idle: idle))
        #expect(decision == AlertDecision(sound: delivered, notification: delivered))
    }

    @Test("Sounds and notifications follow their own settings, and a muted agent gets neither", arguments: [
        (AlertSettings(), AlertDecision(sound: true, notification: false)),  // the defaults
        (AlertSettings(playSounds: false, showNotifications: true), AlertDecision(sound: false, notification: true)),
        (AlertSettings(showNotifications: true, mutedAgents: ["claude-code"]), AlertDecision.silent),
        (AlertSettings(showNotifications: true, mutedAgents: ["antigravity"]),
         AlertDecision(sound: true, notification: true)),
    ])
    func followsSettings(settings: AlertSettings, expected: AlertDecision) {
        var policy = AlertPolicy()
        #expect(policy.decide(alert(agent: "claude-code"), settings: settings, context: context()) == expected)
    }

    @Test("Within 2 s of a sound only a more urgent alert sounds; notifications aren't limited")
    func limitsSounds() {
        var policy = AlertPolicy()
        func sounds(_ kind: TetherEvent.Kind, after seconds: TimeInterval) -> Bool {
            let decision = policy.decide(alert(kind), settings: everything, context: context(after: seconds))
            #expect(decision.notification)
            return decision.sound
        }
        #expect(sounds(.turnFinished, after: 0))
        #expect(!sounds(.turnFinished, after: 1))
        #expect(sounds(.attentionPermission, after: 1.5))   // more urgent
        #expect(!sounds(.attentionInput, after: 3))         // less urgent, 1.5 s after the last sound
        #expect(sounds(.turnFinished, after: 3.5))          // 2 s after the last sound
    }

    @Test("An alert that made no sound doesn't hold back the next one")
    func silentAlertsDontCount() {
        var policy = AlertPolicy()
        _ = policy.decide(alert(.attentionPermission), settings: everything, context: context(frontmost: 100))
        #expect(policy.decide(alert(), settings: everything, context: context(after: 1)).sound)
    }

    @Test("With the terminal in front, a different selected tab means not looking; an unknown tab stays quiet", arguments: [
        ("/dev/ttys004", "/dev/ttys004", false),
        ("/dev/ttys009", "/dev/ttys004", true),
        (nil, "/dev/ttys004", false),            // Automation not allowed, or not a terminal Tether can ask
        ("/dev/ttys009", nil, false),            // the session's own tab is unknown
    ] as [(String?, String?, Bool)])
    func selectedTab(selected: String?, sessionTTY: String?, delivered: Bool) {
        var alert = alert()
        var event = makeEvent(.turnFinished)
        event.host = HostInfo(processChain: [.init(pid: 200, name: "claude"), .init(pid: 100, name: "Terminal")],
                              tty: sessionTTY)
        alert.session = Session(first: event)
        var context = context(frontmost: 100)
        context.selectedTTY = selected
        var policy = AlertPolicy()
        #expect(policy.decide(alert, settings: everything, context: context).sound == delivered)
    }
}
