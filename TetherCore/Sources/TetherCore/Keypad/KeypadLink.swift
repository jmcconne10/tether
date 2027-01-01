import Darwin
import Foundation
import os
import Synchronization

/// A device that may be the keypad.
public struct KeypadDevice: Sendable, Equatable {
    public var path: String
    /// Different each time a device is plugged in.
    public var id: UInt64

    public init(path: String, id: UInt64) {
        self.path = path
        self.id = id
    }
}

public enum KeypadStatus: Sendable, Equatable {
    case notFound
    /// A device is there, but it's stuck, in use by another program, or not the keypad.
    case notResponding
    case connected
}

/// Keeps the keypad up to date from a thread of its own, so a missing or stuck board can't slow anything else down.
/// Use it once: after `stop`, make a new one.
public final class KeypadLink: Sendable {
    private struct State {
        var list = KeypadList(keys: [], more: 0)
        var isStopped = false
        var status: KeypadStatus?
    }

    private let state = Mutex(State())
    private let timings: KeypadTimings
    private let find: @Sendable () -> [KeypadDevice]
    private let onStatus: @Sendable (KeypadStatus) -> Void
    private let onOpen: @Sendable (String) -> Void
    /// A byte written here wakes the thread: the list changed, or it's time to stop.
    private let wakeReader: Int32
    private let wakeWriter: Int32
    private static let log = Logger(subsystem: "io.github.jmcconne10.tether", category: "keypad")

    /// `onOpen` gets the id of the row whose key was tapped. All three closures are called on the link's thread.
    public init(timings: KeypadTimings = KeypadTimings(), find: @escaping @Sendable () -> [KeypadDevice],
                onStatus: @escaping @Sendable (KeypadStatus) -> Void,
                onOpen: @escaping @Sendable (String) -> Void) {
        self.timings = timings
        self.find = find
        self.onStatus = onStatus
        self.onOpen = onOpen
        var ends: [Int32] = [-1, -1]
        _ = pipe(&ends)
        for end in ends {
            _ = fcntl(end, F_SETFL, O_NONBLOCK)
            _ = fcntl(end, F_SETFD, FD_CLOEXEC)
        }
        (wakeReader, wakeWriter) = (ends[0], ends[1])
    }

    /// Runs only once the thread is done, because the thread keeps the link alive.
    deinit {
        close(wakeReader)
        close(wakeWriter)
    }

    /// What the keypad should show from now on.
    public func show(_ list: KeypadList) {
        state.withLock { $0.list = list }
        wake()
    }

    public func start() {
        let thread = Thread { self.run() }
        thread.name = "io.github.jmcconne10.tether.keypad"
        thread.start()
    }

    /// Returns at once; the port closes shortly after.
    public func stop() {
        state.withLock { $0.isStopped = true }
        wake()
    }

    private func wake() {
        var byte: UInt8 = 0
        _ = write(wakeWriter, &byte, 1)  // a full pipe is fine: the thread is being woken already
    }

    private var isStopped: Bool { state.withLock { $0.isStopped } }

    private func report(_ status: KeypadStatus) {
        let isNews = state.withLock { state in
            defer { state.status = status }
            return state.status != status && !state.isStopped
        }
        if isNews { onStatus(status) }
    }

    // MARK: On the thread

    private func run() {
        /// Devices that have said hello, and devices that didn't in time. Both last until the device is unplugged.
        var known: Set<UInt64> = [], strangers: Set<UInt64> = []
        while !isStopped {
            let devices = find()
            known.formIntersection(devices.map(\.id))
            strangers.formIntersection(devices.map(\.id))
            if devices.isEmpty { report(.notFound) }
            for device in devices where !strangers.contains(device.id) && !isStopped {
                let answered = talk(to: device)
                if answered == true { known.insert(device.id) }
                if answered == false, !known.contains(device.id) { strangers.insert(device.id) }
            }
            pause(timings.retryEvery)
        }
    }

    /// Talks until the device is gone, never answers, or the link is stopped. Returns whether it said hello, or nil if the
    /// port failed before that could be known.
    private func talk(to device: KeypadDevice) -> Bool? {
        var conversation = KeypadConversation(timings: timings, at: .now)
        do {
            let port = try SerialPort(path: device.path)
            defer { port.closePort() }
            try port.write(Data("\n".utf8), timeout: timings.writeTimeout)  // ends any half-sent line from before
            while !isStopped {
                let list = state.withLock { $0.list }
                switch conversation.nextStep(showing: list, at: .now) {
                case .askForHello: try port.write(KeypadMessage.askForHello, timeout: timings.writeTimeout)
                case .sendList: try port.write(list.line(at: Date()), timeout: timings.writeTimeout)
                case .giveUp:
                    Self.log.debug("no hello, leaving the device alone")
                    report(.notResponding)
                    return false
                case nil: break
                }
                if wait(for: port, until: conversation.nextDeadline) {
                    for message in conversation.receive(try port.read()) {
                        switch message {
                        case .hello: report(.connected)
                        case .open(let id): onOpen(id)
                        }
                    }
                }
            }
        } catch {
            let failure = error as? SerialPort.Failure
            Self.log.debug("port lost: \(failure?.call ?? "?", privacy: .public) \(failure?.code ?? 0)")
            // An unplugged board is reported as not found by the next search.
            if find().contains(device) { report(.notResponding) }
        }
        return conversation.hasAnswered ? true : nil
    }

    /// Waits for the port to have something to read, and returns whether it does. Ends early when woken.
    private func wait(for port: SerialPort, until deadline: ContinuousClock.Instant) -> Bool {
        var pollers = [pollfd(fd: port.fd, events: Int16(POLLIN), revents: 0),
                       pollfd(fd: wakeReader, events: Int16(POLLIN), revents: 0)]
        _ = poll(&pollers, 2, ContinuousClock.now.duration(to: deadline).pollMilliseconds)
        if pollers[1].revents != 0 { drainWakes() }
        return pollers[0].revents != 0
    }

    /// Waits the whole time unless the link is stopped: a changed list is no reason to look for the board sooner.
    private func pause(_ duration: Duration) {
        let deadline = ContinuousClock.now + duration
        while !isStopped, ContinuousClock.now < deadline {
            var poller = pollfd(fd: wakeReader, events: Int16(POLLIN), revents: 0)
            _ = poll(&poller, 1, ContinuousClock.now.duration(to: deadline).pollMilliseconds)
            if poller.revents != 0 { drainWakes() }
        }
    }

    private func drainWakes() {
        var buffer = [UInt8](repeating: 0, count: 256)
        while read(wakeReader, &buffer, buffer.count) > 0 {}
    }
}
