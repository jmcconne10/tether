import Foundation
import Network
import os
import Security
import Synchronization

public enum KeypadWifiStatus: Sendable, Equatable {
    /// Waiting for the keypad to connect.
    case searching
    /// The service isn't being announced, so the keypad can't find this Mac. macOS gives no reason, but the likely one is that
    /// the user hasn't allowed Tether under Local Network.
    case blocked
    case connected
}

/// Keeps the keypad up to date over Wi-Fi (docs/protocol.md §5). The keypad connects to the Mac, so this listens, announces
/// itself, and talks to the newest connection that has the key. `KeypadLink` does the same over USB.
/// Use it once: after `stop`, make a new one.
public actor KeypadWifiLink {
    /// The connection that passed the key check.
    private struct Peer {
        var connection: NWConnection
        var conversation: KeypadConversation
        /// A message is still on its way out. The next one waits, so a slow board gets the newest list and not a backlog.
        var isSending = false
        /// Tells the newest timer from older ones.
        var timer = 0
    }

    /// Everything runs on this queue, including what Network calls back.
    private let queue = DispatchSerialQueue(label: "io.github.jmcconne10.tether.keypad-wifi")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let key: Data
    private let serviceName: String?
    private let timings: KeypadTimings
    private let onStatus: @Sendable (KeypadWifiStatus) -> Void
    private let onOpen: @Sendable (String) -> Void

    private var list = KeypadList(keys: [], more: 0)
    private var isStopped = false
    private var status: KeypadWifiStatus?
    private var listener: NWListener?
    private var isAnnounced = false
    /// Connections that haven't proved they have the key.
    private var strangers: [NWConnection] = []
    private var peer: Peer?
    private let listeningPort = Mutex<UInt16?>(nil)

    private static let maxStrangers = 4
    private static let log = Logger(subsystem: "io.github.jmcconne10.tether", category: "keypad-wifi")

    /// `onOpen` gets the id of the row whose key was tapped. Both closures are called on the link's queue.
    /// Without a `serviceName` nothing is announced, for tests.
    public init(key: Data, serviceName: String?, timings: KeypadTimings = KeypadTimings(),
                onStatus: @escaping @Sendable (KeypadWifiStatus) -> Void, onOpen: @escaping @Sendable (String) -> Void) {
        self.key = key
        self.serviceName = serviceName
        self.timings = timings
        self.onStatus = onStatus
        self.onOpen = onOpen
    }

    /// What the keypad should show from now on.
    public nonisolated func show(_ list: KeypadList) {
        perform { link in
            link.list = list
            link.talk()
        }
    }

    public nonisolated func start() { perform { $0.listen() } }

    /// Returns at once; the port and the connection close shortly after.
    public nonisolated func stop() {
        perform { link in
            link.isStopped = true
            link.closeListener()
            link.strangers.forEach { $0.cancel() }
            link.strangers = []
            link.peer?.connection.cancel()
            link.peer = nil
        }
    }

    /// Where it's listening, for tests: the keypad finds the port through Bonjour.
    nonisolated var port: UInt16? { listeningPort.withLock { $0 } }

    /// Runs on the queue, in the order called.
    private nonisolated func perform(after delay: Duration = .zero,
                                     _ work: @escaping @Sendable (isolated KeypadWifiLink) -> Void) {
        let run: @Sendable () -> Void = { self.assumeIsolated(work) }
        if delay > .zero {
            queue.asyncAfter(deadline: .now() + delay / .seconds(1), execute: run)
        } else {
            queue.async(execute: run)
        }
    }

    private func report(_ status: KeypadWifiStatus) {
        guard status != self.status, !isStopped else { return }
        self.status = status
        onStatus(status)
    }

    // MARK: Listening

    private func listen() {
        guard !isStopped else { return }
        closeListener()
        let listener: NWListener
        do { listener = try NWListener(using: Self.parameters(key: key)) } catch {
            Self.log.error("can't listen: \(error)")
            perform(after: timings.retryEvery) { $0.listen() }
            return
        }
        if let serviceName { listener.service = .init(name: serviceName, type: "_tether-keypad._tcp") }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            self?.assumeIsolated { link in
                guard let listener, listener === link.listener else { return }
                switch state {
                case .ready: link.listeningPort.withLock { $0 = listener.port?.rawValue }
                case .failed(let error):
                    Self.log.error("stopped listening: \(error)")
                    link.closeListener()
                    link.perform(after: link.timings.retryEvery) { if $0.listener == nil { $0.listen() } }
                default: break
                }
            }
        }
        listener.serviceRegistrationUpdateHandler = { [weak self, weak listener] change in
            self?.assumeIsolated { link in
                guard let listener, listener === link.listener else { return }
                if case .add = change {
                    link.isAnnounced = true
                    Self.log.debug("announced")
                    if link.peer == nil { link.report(.searching) }
                } else {
                    link.isAnnounced = false
                    link.checkAnnouncement(of: listener)
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.assumeIsolated { $0.accept(connection) } }
        self.listener = listener
        listener.start(queue: queue)
        if serviceName == nil { report(.searching) } else { checkAnnouncement(of: listener) }
    }

    /// Starts again if macOS hasn't announced the service in time. It gives no error when the user has refused (M14, step 1).
    private func checkAnnouncement(of listener: NWListener) {
        perform(after: timings.announceWithin) { [weak listener] link in
            guard let listener, listener === link.listener, !link.isAnnounced else { return }
            Self.log.debug("not announced in time, starting again")
            if link.peer == nil { link.report(.blocked) }
            link.listen()
        }
    }

    private func closeListener() {
        listener?.cancel()
        listener = nil
        isAnnounced = false
        listeningPort.withLock { $0 = nil }
    }

    private static func parameters(key: Data) -> NWParameters {
        func bytes(_ data: Data) -> dispatch_data_t { data.withUnsafeBytes { DispatchData(bytes: $0) } as dispatch_data_t }
        let tls = NWProtocolTLS.Options()
        let security = tls.securityProtocolOptions
        sec_protocol_options_add_pre_shared_key(security, bytes(key), bytes(Data("tether-keypad".utf8)))
        sec_protocol_options_append_tls_ciphersuite(
            security, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        // The board's side only works with 1.2.
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
        // Otherwise a device that once had the right key can carry on its old session without being checked against the key
        // again (found by a test in M14), and "Forget" has to shut out a lost keypad.
        sec_protocol_options_set_tls_resumption_enabled(security, false)
        sec_protocol_options_set_tls_tickets_enabled(security, false)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionDropTime = 10  // a board that lost power never says goodbye
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.acceptLocalOnly = true
        return parameters
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        guard !isStopped, strangers.count < Self.maxStrangers else {
            connection.cancel()
            return
        }
        strangers.append(connection)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            self?.assumeIsolated { link in
                guard let connection else { return }
                switch state {
                case .ready: link.welcome(connection)  // only now has it proved that it has the key
                case .failed, .cancelled, .waiting: link.drop(connection)
                default: break
                }
            }
        }
        connection.start(queue: queue)
        perform(after: timings.keyCheckWithin) { [weak connection] link in
            if let connection, link.strangers.contains(where: { $0 === connection }) { link.drop(connection) }
        }
    }

    /// The newest keypad wins: the connection before it may be one that lost power.
    private func welcome(_ connection: NWConnection) {
        guard strangers.contains(where: { $0 === connection }) else { return }
        strangers.removeAll { $0 === connection }
        let old = peer?.connection
        peer = Peer(connection: connection, conversation: KeypadConversation(timings: timings, at: .now))
        old?.cancel()
        Self.log.debug("a keypad with the key connected")
        receive(from: connection)
        talk()
    }

    private func drop(_ connection: NWConnection) {
        connection.cancel()
        strangers.removeAll { $0 === connection }
        guard peer?.connection === connection else { return }
        peer = nil
        Self.log.debug("the keypad is gone")
        report(isAnnounced || serviceName == nil ? .searching : .blocked)
    }

    private func receive(from connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4_096) { [weak self, weak connection] data, _, done, error in
            self?.assumeIsolated { link in
                guard let connection, link.peer?.connection === connection else { return }
                for message in link.peer?.conversation.receive(data ?? Data()) ?? [] {
                    switch message {
                    case .hello: link.report(.connected)
                    case .open(let id): link.onOpen(id)
                    case .wifi: break  // setup goes over USB only
                    }
                }
                if done || error != nil {
                    link.drop(connection)
                } else {
                    link.talk()
                    link.receive(from: connection)
                }
            }
        }
    }

    /// Sends what's due, and sets a timer for the next time something will be.
    private func talk() {
        guard var peer, !peer.isSending else { return }
        let step = peer.conversation.nextStep(showing: list, at: .now)
        peer.isSending = step == .askForHello || step == .sendList
        peer.timer += 1
        self.peer = peer
        switch step {
        case .askForHello: send(KeypadMessage.askForHello, to: peer.connection)
        case .sendList: send(list.line(at: Date()), to: peer.connection)
        case .giveUp: drop(peer.connection)
        case nil:
            perform(after: max(.milliseconds(1), ContinuousClock.now.duration(to: peer.conversation.nextDeadline))) {
                [connection = peer.connection, timer = peer.timer] link in
                if link.peer?.connection === connection, link.peer?.timer == timer { link.talk() }
            }
        }
    }

    private func send(_ line: Data, to connection: NWConnection) {
        connection.send(content: line, completion: .contentProcessed { [weak self, weak connection] error in
            self?.assumeIsolated { link in
                guard let connection, link.peer?.connection === connection else { return }
                link.peer?.isSending = false
                if error == nil { link.talk() } else { link.drop(connection) }
            }
        })
    }
}
