import AppKit
import Observation
import os
import TetherCore

/// The "Show on Desk Keypad" setting and its Wi-Fi setting (both off by default), and the links that keep the keypad up to
/// date while they're on. A tapped key opens its session. Off, Tether neither opens a USB device nor looks for one, and it
/// opens no network port.
///
/// With Wi-Fi on, both links run and the keypad picks: USB when it's plugged into this Mac, else Wi-Fi. It sends each tap over
/// the one it's using, so no tap counts twice.
@MainActor
@Observable
final class KeypadController {
    /// How setting up or forgetting the keypad's Wi-Fi is going.
    enum WifiSetup: Equatable {
        case idle, working, saved
        case forgotten(keypadToo: Bool)
        case failed(String)
    }

    private(set) var isEnabled: Bool
    private(set) var isWifiOn: Bool
    /// The keypad has been set up for Wi-Fi from this Mac.
    private(set) var hasWifiKey: Bool
    private(set) var wifiSetup = WifiSetup.idle
    private var usbStatus = KeypadStatus.notFound
    /// nil while Wi-Fi is off.
    private var wifiStatus: KeypadWifiStatus?

    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let jumper: JumpController
    @ObservationIgnored private let keyFile = KeypadKeyFile(path: SupportPaths.supportFolder() + "/keypad-key")
    @ObservationIgnored private var link: KeypadLink?
    @ObservationIgnored private var wifiLink: KeypadWifiLink?
    /// What the keypad shows now, for a link that starts later.
    @ObservationIgnored private var list: KeypadList?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    /// These tell news from the current link apart from late news from a link that was just stopped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var wifiGeneration = 0

    private static let key = "showOnKeypad", wifiKey = "keypadOverWifi"
    private static let log = Logger(subsystem: "io.github.jmcconne10.tether", category: "keypad")

    init(store: SessionStore, jumper: JumpController) {
        self.store = store
        self.jumper = jumper
        UserDefaults.standard.register(defaults: [Self.key: false, Self.wifiKey: false])
        isEnabled = UserDefaults.standard.bool(forKey: Self.key)
        isWifiOn = UserDefaults.standard.bool(forKey: Self.wifiKey)
        hasWifiKey = keyFile.load() != nil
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

    // MARK: Status

    var isOnUSB: Bool { isEnabled && usbStatus == .connected }
    var isOnWifi: Bool { wifiStatus == .connected && !isOnUSB }
    var wifiIsBlocked: Bool { wifiStatus == .blocked }

    var statusTitle: String {
        if isOnUSB { return "connected by USB" }
        if isOnWifi { return "connected over Wi-Fi" }
        return usbStatus == .notResponding ? "not responding" : "not found"
    }

    func openLocalNetworkSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Wi-Fi

    func setWifi(_ on: Bool) {
        isWifiOn = on
        UserDefaults.standard.set(on, forKey: Self.wifiKey)
        disconnectWifi()
        if on { connectWifi() }
    }

    /// Sends the details to the plugged-in keypad, and turns Wi-Fi on once it has saved them. The password isn't kept.
    func setUpWifi(ssid: String, password: String) {
        guard wifiSetup != .working, let link else { return }
        let details: KeypadWifiSetup?
        do {
            // Saved before it's sent, so a lost answer can't leave the two sides with different keys.
            details = KeypadWifiSetup(ssid: ssid, password: password, key: try keyFile.loadOrMake())
        } catch {
            Self.log.error("can't save the keypad's key: \(error)")
            wifiSetup = .failed("Tether couldn't save the keypad's key in its support folder.")
            return
        }
        guard let details else {
            wifiSetup = .failed("The network name can be at most \(KeypadWifiSetup.maxNameBytes) bytes, and the password at most \(KeypadWifiSetup.maxPasswordBytes).")
            return
        }
        wifiSetup = .working
        link.setUpWifi(details) { [weak self] result in
            Self.onMain { self?.setUpEnded(result) }
        }
    }

    private func setUpEnded(_ result: KeypadSetupResult) {
        hasWifiKey = keyFile.load() != nil
        switch result {
        case .saved:
            wifiSetup = .saved
            setWifi(true)
        case .refused: wifiSetup = .failed("The keypad couldn't save these details. Check them and try again.")
        case .noAnswer: wifiSetup = .failed("The keypad didn't answer. Its firmware may be too old for Wi-Fi.")
        case .notConnected: wifiSetup = .failed("The keypad isn't connected by USB.")
        }
    }

    /// Without the key, a lost keypad gets nothing. One that's plugged in is told to forget its details too.
    func forgetWifi() {
        guard wifiSetup != .working else { return }
        setWifi(false)
        do { try keyFile.delete() } catch {
            Self.log.error("can't delete the keypad's key: \(error)")
            wifiSetup = .failed("Tether couldn't delete the keypad's key from its support folder.")
            return
        }
        hasWifiKey = false
        guard let link else {
            wifiSetup = .forgotten(keypadToo: false)
            return
        }
        wifiSetup = .working
        link.setUpWifi(.forget) { [weak self] result in
            Self.onMain { self?.wifiSetup = .forgotten(keypadToo: result == .saved) }
        }
    }

    /// For a window that's just been opened: old messages would confuse.
    func clearWifiMessage() {
        if wifiSetup != .working { wifiSetup = .idle }
    }

    private func connectWifi() {
        guard isEnabled, isWifiOn, wifiLink == nil, let key = keyFile.load() else { return }
        wifiStatus = .searching
        wifiGeneration += 1
        let generation = wifiGeneration
        let link = KeypadWifiLink(key: key, serviceName: "Tether", onStatus: { [weak self] status in
            Self.onMain {
                guard let self, self.wifiGeneration == generation else { return }
                self.wifiStatus = status
            }
        }, onOpen: { [weak self] id in
            Self.onMain {
                guard let self, self.wifiGeneration == generation else { return }
                self.open(id)
            }
        })
        wifiLink = link
        if let list { link.show(list) }
        link.start()
    }

    private func disconnectWifi() {
        wifiGeneration += 1
        wifiLink?.stop()
        wifiLink = nil
        wifiStatus = nil
    }

    // MARK: USB

    private func connect() {
        usbStatus = .notFound
        generation += 1
        let generation = self.generation
        let link = KeypadLink(find: { KeypadFinder.devices() }, onStatus: { [weak self] status in
            Self.onMain {
                guard let self, self.generation == generation else { return }
                self.usbStatus = status
            }
        }, onOpen: { [weak self] id in
            Self.onMain {
                guard let self, self.generation == generation else { return }
                self.open(id)
            }
        })
        self.link = link
        watchTask = Task { [weak self, store] in
            var slots = KeypadSlots()
            // Keys are assigned even while the board is unplugged, so they're the same when it's back.
            for await rows in Observations({ store.sortedSessions.map { KeypadRow(session: $0, agent: $0.agentLabel) } }) {
                guard let self, self.generation == generation else { return }
                let list = slots.place(rows)
                self.list = list
                self.link?.show(list)
                self.wifiLink?.show(list)
            }
        }
        link.start()
        connectWifi()
    }

    private func disconnect() {
        generation += 1
        watchTask?.cancel()
        watchTask = nil
        link?.stop()
        link = nil
        list = nil
        disconnectWifi()
    }

    /// A tap is the user's own click, so it does exactly what clicking the row in the notch does.
    private func open(_ id: String) {
        guard let key = store.key(forID: id) else {
            Self.log.debug("tap ignored: the session has ended")
            return
        }
        Self.log.debug("tap: opening the session")
        jumper.jump(to: key)
    }

    /// The links call back on their own threads. DispatchQueue.main keeps their news in order.
    private nonisolated static func onMain(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }
}
