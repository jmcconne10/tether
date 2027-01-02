import Foundation
import Synchronization
import Testing
@testable import TetherCore

/// Plays the board on the far end of a pseudo-terminal, which behaves like a serial port without any hardware.
private final class FakeBoard: Sendable {
    let path: String
    private let fd: Int32
    private let received = Mutex(Data())
    private let isOpen = Mutex(true)

    init() throws {
        fd = posix_openpt(O_RDWR | O_NOCTTY)
        try #require(fd >= 0 && grantpt(fd) == 0 && unlockpt(fd) == 0)
        path = String(cString: try #require(ptsname(fd)))
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
    }

    deinit { unplug() }

    func say(_ text: String) { _ = text.withCString { write(fd, $0, strlen($0)) } }

    /// What's been sent so far.
    var heard: String {
        received.withLock { data in
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while isOpen.withLock({ $0 }) {
                let count = read(fd, &buffer, buffer.count)
                guard count > 0 else { break }
                data.append(contentsOf: buffer[0..<count])
            }
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// Nobody has the port open: reading the board's end then gives "end of file" instead of "nothing yet".
    var portIsClosed: Bool {
        _ = heard
        var byte: UInt8 = 0
        return read(fd, &byte, 1) == 0
    }

    func unplug() {
        isOpen.withLock { open in
            if open { close(fd) }
            open = false
        }
    }
}

/// Waits for something another thread does. A timeout makes the test fail instead of hanging. It's long on GitHub, whose
/// busy runners once took over 2 s (M13), and short here, so that a failing test doesn't take minutes.
func eventually(_ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(ProcessInfo.processInfo.environment["CI"] == nil ? 3 : 20)
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

extension FakeBoard {
    /// Says hello once asked, as the real board does. Anything said before the port is open is lost.
    fileprivate func answerHello() async {
        #expect(await eventually { heard.contains("hello") })
        say("{\"v\":1,\"type\":\"hello\"}\n")
    }
}

/// One at a time: each has a thread with short time limits, which the others could hold up.
@Suite(.serialized) struct KeypadLinkTests {
    private static let helloText = "{\"v\":1,\"type\":\"hello\"}\n"
    private let devices = Shared<[KeypadDevice]>([])
    private let statuses = Shared<[KeypadStatus]>([])
    private let opened = Shared<[String]>([])
    private let setups = Shared<[KeypadSetupResult]>([])
    private let setup = KeypadWifiSetup(ssid: "Home", password: "correct horse", key: Data(repeating: 7, count: 32))!

    /// A value the link's thread and the test share.
    final class Shared<Value: Sendable>: Sendable {
        private let value: Mutex<Value>
        init(_ value: Value) { self.value = Mutex(value) }
        func get() -> Value { value.withLock { $0 } }
        func set(_ change: (inout Value) -> Void) { value.withLock { change(&$0) } }
    }

    /// `giveUpAfter` is long unless a test is about giving up: a slow machine could otherwise drop the board for good.
    private func makeLink(giveUpAfter: Duration = .seconds(60), setupAnswerWithin: Duration = .seconds(60)) -> KeypadLink {
        var timings = KeypadTimings()
        timings.askEvery = .milliseconds(20)
        timings.giveUpAfter = giveUpAfter
        timings.setupAnswerWithin = setupAnswerWithin
        timings.resendEvery = .milliseconds(100)
        timings.retryEvery = .milliseconds(20)
        timings.writeTimeout = .milliseconds(100)
        return KeypadLink(timings: timings, find: { [devices] in devices.get() },
                          onStatus: { [statuses] status in statuses.set { $0.append(status) } },
                          onOpen: { [opened] id in opened.set { $0.append(id) } })
    }

    private func list(_ name: String) -> KeypadList { KeypadList(keys: [makeRow("a", name: name)], more: 0) }

    @Test("The board gets no project name until it says hello, and then follows each change")
    func conversation() async throws {
        let board = try FakeBoard()
        devices.set { $0 = [KeypadDevice(path: board.path, id: 1)] }
        let link = makeLink()
        link.show(list("first-project"))
        link.start()
        defer { link.stop() }
        #expect(await eventually { board.heard.hasPrefix("\n" + Self.helloText) })
        #expect(!board.heard.contains("first-project"))
        board.say("startup text\r\n" + Self.helloText)
        #expect(await eventually { board.heard.contains("first-project") })
        #expect(statuses.get().last == .connected)
        link.show(list("second-project"))
        #expect(await eventually { board.heard.contains("second-project") })
    }

    @Test("Each tap on a key is passed on, in order")
    func taps() async throws {
        let board = try FakeBoard()
        devices.set { $0 = [KeypadDevice(path: board.path, id: 1)] }
        let link = makeLink()
        link.start()
        defer { link.stop() }
        await board.answerHello()
        #expect(await eventually { statuses.get().last == .connected })
        board.say("{\"v\":1,\"type\":\"open\",\"id\":\"claude-code:a\"}\n{\"v\":1,\"type\":\"open\",\"id\":\"claude-code:b\"}\n")
        #expect(await eventually { opened.get() == ["claude-code:a", "claude-code:b"] })
    }

    @Test("After an unplug it says so, and finds the board again by itself")
    func replug() async throws {
        let first = try FakeBoard()
        devices.set { $0 = [KeypadDevice(path: first.path, id: 1)] }
        let link = makeLink()
        link.show(list("demo"))
        link.start()
        defer { link.stop() }
        await first.answerHello()
        #expect(await eventually { statuses.get().last == .connected })
        devices.set { $0 = [] }
        first.unplug()
        #expect(await eventually { statuses.get().last == .notFound })
        let second = try FakeBoard()
        devices.set { $0 = [KeypadDevice(path: second.path, id: 2)] }
        #expect(await eventually { second.heard.contains("hello") })
        second.say(Self.helloText)
        #expect(await eventually { second.heard.contains("demo") })
    }

    @Test("A device that never says hello is left alone until it's replugged, and doesn't keep the real board waiting")
    func stranger() async throws {
        let stranger = try FakeBoard(), board = try FakeBoard()
        devices.set { $0 = [KeypadDevice(path: stranger.path, id: 1)] }
        let link = makeLink(giveUpAfter: .seconds(1))
        link.start()
        defer { link.stop() }
        #expect(await eventually { statuses.get().last == .notResponding })
        let heard = stranger.heard
        devices.set { $0.append(KeypadDevice(path: board.path, id: 2)) }
        #expect(await eventually { board.heard.contains("hello") })
        board.say(Self.helloText)
        #expect(await eventually { board.heard.contains("sessions") })
        #expect(stranger.heard == heard)
        devices.set { $0 = [KeypadDevice(path: stranger.path, id: 3)] }
        board.unplug()
        #expect(await eventually { stranger.heard.count > heard.count })
    }

    @Test("A board that stops reading counts as lost, and is tried again even if it stays silent")
    func stuck() async throws {
        let board = try FakeBoard()
        devices.set { $0 = [KeypadDevice(path: board.path, id: 1)] }
        let link = makeLink()
        link.show(KeypadList(keys: (0..<9).map { makeRow("\($0)", name: String(repeating: "x", count: 64)) }, more: 0))
        link.start()
        defer { link.stop() }
        await board.answerHello()
        #expect(await eventually { statuses.get().last == .connected })
        // Nothing reads the board's end, so its buffer fills up.
        #expect(await eventually { statuses.get().last == .notResponding })
        _ = board.heard
        #expect(await eventually {
            if board.heard.hasSuffix(Self.helloText) { board.say(Self.helloText) }  // the board answers every time
            return statuses.get().last == .connected
        })
    }

    /// A link that's talking to a board, and the board.
    private func connected(setupAnswerWithin: Duration = .seconds(60)) async throws -> (KeypadLink, FakeBoard) {
        let board = try FakeBoard()
        devices.set { $0 = [KeypadDevice(path: board.path, id: 1)] }
        let link = makeLink(setupAnswerWithin: setupAnswerWithin)
        link.start()
        await board.answerHello()
        #expect(await eventually { statuses.get().last == .connected })
        return (link, board)
    }

    @Test("The board gets the Wi-Fi details once, and its answer is passed on", arguments: [
        ("true", KeypadSetupResult.saved), ("false", .refused),
    ])
    func wifiSetup(ok: String, result: KeypadSetupResult) async throws {
        let (link, board) = try await connected()
        defer { link.stop() }
        link.setUpWifi(setup) { [setups] result in setups.set { $0.append(result) } }
        #expect(await eventually { board.heard.contains("correct horse") })
        #expect(setups.get() == [])
        board.say("{\"v\":1,\"type\":\"wifi\",\"ok\":\(ok)}\n")
        #expect(await eventually { setups.get() == [result] })
        link.show(list("afterwards"))
        #expect(await eventually { board.heard.contains("afterwards") })
        #expect(board.heard.components(separatedBy: "correct horse").count == 2)
    }

    @Test("With no board that has said hello, the Wi-Fi details aren't sent, not even to one that says hello later")
    func wifiSetupUnconnected() async throws {
        let board = try FakeBoard()
        devices.set { $0 = [KeypadDevice(path: board.path, id: 1)] }
        let link = makeLink()
        link.show(list("demo"))
        link.start()
        defer { link.stop() }
        #expect(await eventually { board.heard.contains("hello") })
        link.setUpWifi(setup) { [setups] result in setups.set { $0.append(result) } }
        #expect(await eventually { setups.get() == [.notConnected] })
        board.say(Self.helloText)
        #expect(await eventually { board.heard.contains("demo") })
        #expect(!board.heard.contains("correct horse"))
    }

    @Test("A board that doesn't know about Wi-Fi gives no answer, and still shows the sessions")
    func wifiSetupUnanswered() async throws {
        let (link, board) = try await connected(setupAnswerWithin: .milliseconds(50))
        defer { link.stop() }
        link.setUpWifi(setup) { [setups] result in setups.set { $0.append(result) } }
        #expect(await eventually { setups.get() == [.noAnswer] })
        link.show(list("afterwards"))
        #expect(await eventually { board.heard.contains("afterwards") })
        #expect(statuses.get().last == .connected)
    }

    @Test("Unplugging the board before it answers counts as no answer")
    func wifiSetupUnplugged() async throws {
        let (link, board) = try await connected()
        defer { link.stop() }
        link.setUpWifi(setup) { [setups] result in setups.set { $0.append(result) } }
        #expect(await eventually { board.heard.contains("correct horse") })
        devices.set { $0 = [] }
        board.unplug()
        #expect(await eventually { setups.get() == [.noAnswer] })
    }

    @Test("Stopping closes the port, so another program can use it")
    func stop() async throws {
        let board = try FakeBoard()
        devices.set { $0 = [KeypadDevice(path: board.path, id: 1)] }
        let link = makeLink()
        link.start()
        await board.answerHello()
        #expect(await eventually { statuses.get().last == .connected })
        #expect(!board.portIsClosed)
        link.stop()
        #expect(await eventually { board.portIsClosed })
    }
}
