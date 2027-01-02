import Foundation
import Network
import Security
import Synchronization
import Testing
@testable import TetherCore

/// Plays the keypad: connects inside this Mac with the encryption the real one uses (docs/protocol.md §5).
private final class FakeWifiBoard: Sendable {
    private let connection: NWConnection
    private let received = Mutex(Data())
    private let isReady = Mutex(false)
    private let isOver = Mutex(false)

    /// With no key it only opens the connection, and never starts the encryption.
    init(port: UInt16, key: Data?) {
        var tls: NWProtocolTLS.Options?
        if let key {
            func bytes(_ data: Data) -> dispatch_data_t { data.withUnsafeBytes { DispatchData(bytes: $0) } as dispatch_data_t }
            let options = NWProtocolTLS.Options()
            let security = options.securityProtocolOptions
            sec_protocol_options_add_pre_shared_key(security, bytes(key), bytes(Data("tether-keypad".utf8)))
            sec_protocol_options_append_tls_ciphersuite(
                security, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
            sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
            sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
            tls = options
        }
        connection = NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: NWParameters(tls: tls))
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.isReady.withLock { $0 = true }
            case .failed, .cancelled, .waiting: self?.isOver.withLock { $0 = true }
            default: break
            }
        }
        connection.start(queue: DispatchQueue(label: "fake-wifi-board"))
        read()
    }

    deinit { connection.cancel() }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self else { return }
            if let data { received.withLock { $0.append(data) } }
            if done || error != nil { isOver.withLock { $0 = true } } else { read() }
        }
    }

    func say(_ text: String) { connection.send(content: Data(text.utf8), completion: .idempotent) }
    func hangUp() { connection.cancel() }
    var heard: String { received.withLock { String(decoding: $0, as: UTF8.self) } }
    var connected: Bool { isReady.withLock { $0 } }
    /// Refused, or closed by the other side.
    var ended: Bool { isOver.withLock { $0 } }
}

/// The real link and a real encrypted connection. Only Bonjour is left out, so this also runs on GitHub.
@Suite(.serialized) struct KeypadWifiLinkTests {
    private static let helloText = "{\"v\":1,\"type\":\"hello\"}\n"
    private let key = Data((0..<32).map { UInt8($0) })
    private let statuses = KeypadLinkTests.Shared<[KeypadWifiStatus]>([])
    private let opened = KeypadLinkTests.Shared<[String]>([])

    private func startLink(_ change: (inout KeypadTimings) -> Void = { _ in }) async throws -> (KeypadWifiLink, UInt16) {
        var timings = KeypadTimings()
        timings.askEvery = .milliseconds(50)
        timings.giveUpAfter = .seconds(60)
        timings.resendEvery = .milliseconds(200)
        change(&timings)
        let link = KeypadWifiLink(key: key, serviceName: nil, timings: timings,
                                  onStatus: { [statuses] status in statuses.set { $0.append(status) } },
                                  onOpen: { [opened] id in opened.set { $0.append(id) } })
        link.show(list("first-project"))
        link.start()
        try #require(await eventually { link.port != nil })
        return (link, try #require(link.port))
    }

    private func list(_ name: String) -> KeypadList { KeypadList(keys: [makeRow("a", name: name)], more: 0) }

    @Test("A keypad with the key is asked for hello, then gets the sessions and each change, and its taps are passed on")
    func conversation() async throws {
        let (link, port) = try await startLink()
        defer { link.stop() }
        let board = FakeWifiBoard(port: port, key: key)
        try #require(await eventually { board.heard.hasPrefix(Self.helloText) })
        #expect(!board.heard.contains("first-project"))
        board.say("{\"type\":\"open\",\"id\":\"too-early\"}\n" + Self.helloText)
        #expect(await eventually { board.heard.contains("first-project") })
        #expect(statuses.get().last == .connected)
        link.show(list("second-project"))
        #expect(await eventually { board.heard.contains("second-project") })
        board.say("{\"type\":\"open\",\"id\":\"claude-code:a\"}\n")
        #expect(await eventually { opened.get() == ["claude-code:a"] })
    }

    @Test("A wrong key gets nothing, can't send a tap, and doesn't disturb the keypad that's connected")
    func wrongKey() async throws {
        let (link, port) = try await startLink()
        defer { link.stop() }
        let board = FakeWifiBoard(port: port, key: key)
        board.say(Self.helloText)
        try #require(await eventually { board.heard.contains("first-project") })
        let stranger = FakeWifiBoard(port: port, key: Data(repeating: 9, count: 32))
        stranger.say(Self.helloText + "{\"type\":\"open\",\"id\":\"claude-code:a\"}\n")
        #expect(await eventually { stranger.ended })
        #expect(stranger.heard == "" && !stranger.connected)
        #expect(opened.get() == [])
        link.show(list("second-project"))
        #expect(await eventually { board.heard.contains("second-project") })
        #expect(statuses.get() == [.searching, .connected])
    }

    @Test("A connection that never starts the encryption gets nothing and is closed")
    func silentStranger() async throws {
        let (link, port) = try await startLink { $0.keyCheckWithin = .milliseconds(200) }
        defer { link.stop() }
        let stranger = FakeWifiBoard(port: port, key: nil)
        #expect(await eventually { stranger.connected })
        #expect(await eventually { stranger.ended })
        #expect(stranger.heard == "")
    }

    @Test("Only four strangers at a time are let in, and the keypad gets in once they're closed")
    func strangerLimit() async throws {
        let (link, port) = try await startLink { $0.keyCheckWithin = .seconds(1) }
        defer { link.stop() }
        let strangers = (0..<4).map { _ in FakeWifiBoard(port: port, key: nil) }
        try #require(await eventually { strangers.allSatisfy(\.connected) })
        try await Task.sleep(for: .milliseconds(100))  // the link hears of them a moment later
        let fifth = FakeWifiBoard(port: port, key: nil)
        #expect(await eventually { fifth.ended })
        #expect(strangers.allSatisfy { !$0.ended })
        #expect(await eventually { strangers.allSatisfy(\.ended) })
        let board = FakeWifiBoard(port: port, key: key)
        #expect(await eventually { board.heard.contains("hello") })
    }

    @Test("A new connection with the key replaces the old one, which may be a keypad that lost power")
    func replaces() async throws {
        let (link, port) = try await startLink()
        defer { link.stop() }
        let old = FakeWifiBoard(port: port, key: key)
        old.say(Self.helloText)
        try #require(await eventually { old.heard.contains("first-project") })
        let new = FakeWifiBoard(port: port, key: key)
        new.say(Self.helloText)
        #expect(await eventually { new.heard.contains("first-project") })
        #expect(await eventually { old.ended })
        link.show(list("second-project"))
        #expect(await eventually { new.heard.contains("second-project") })
        #expect(!old.heard.contains("second-project"))
        #expect(statuses.get() == [.searching, .connected])
    }

    @Test("When the keypad goes away the status says so, and it can come back")
    func comesBack() async throws {
        let (link, port) = try await startLink()
        defer { link.stop() }
        let first = FakeWifiBoard(port: port, key: key)
        first.say(Self.helloText)
        try #require(await eventually { statuses.get().last == .connected })
        first.hangUp()
        #expect(await eventually { statuses.get().last == .searching })
        let second = FakeWifiBoard(port: port, key: key)
        second.say(Self.helloText)
        #expect(await eventually { statuses.get().last == .connected })
    }

    @Test("With nothing changing, the list still goes out often enough to keep the keypad from saying Disconnected")
    func repeats() async throws {
        let (link, port) = try await startLink()
        defer { link.stop() }
        let board = FakeWifiBoard(port: port, key: key)
        board.say(Self.helloText)
        #expect(await eventually { board.heard.components(separatedBy: "first-project").count > 4 })
    }

    @Test("Stopping hangs up and closes the port")
    func stops() async throws {
        let (link, port) = try await startLink()
        let board = FakeWifiBoard(port: port, key: key)
        try #require(await eventually { board.connected })
        link.stop()
        #expect(await eventually { board.ended })
        #expect(await eventually { link.port == nil })
        let late = FakeWifiBoard(port: port, key: key)
        #expect(await eventually { late.ended })
        #expect(!late.connected)
    }
}
