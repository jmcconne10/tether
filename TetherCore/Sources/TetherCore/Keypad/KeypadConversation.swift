import Foundation

/// The keypad's timings (docs/protocol.md §5). Tests of the real loop shorten them.
public struct KeypadTimings: Sendable {
    /// Between two requests for `hello`.
    public var askEvery: Duration = .seconds(1)
    /// How long a device gets to say `hello`.
    public var giveUpAfter: Duration = .seconds(10)
    /// The longest gap between two lists. The board shows "Disconnected" after 15 s.
    public var resendEvery: Duration = .seconds(5)
    /// How long to wait before looking for the board again.
    public var retryEvery: Duration = .seconds(3)
    /// How long the board gets to say whether it saved its Wi-Fi details.
    public var setupAnswerWithin: Duration = .seconds(5)
    /// Wi-Fi: how long a new connection gets to prove that it has the key.
    public var keyCheckWithin: Duration = .seconds(5)
    /// Wi-Fi: how long macOS gets to announce the service. It took 4.5 s at most when allowed, and says nothing when it isn't.
    public var announceWithin: Duration = .seconds(10)
    /// How long the board may leave a message unread.
    public var writeTimeout: Duration = .seconds(2)

    public init() {}
}

/// What to say to the device on an open port, and when. Pure logic: KeypadLink does the reading and writing.
struct KeypadConversation {
    enum Step: Equatable { case askForHello, sendList, giveUp }

    /// The board has said hello. Until then it may be someone else's device, so it gets no session data.
    private(set) var hasAnswered = false
    /// When to call `nextStep` again if nothing else happens.
    private(set) var nextDeadline: ContinuousClock.Instant

    private let timings: KeypadTimings
    private let startedAt: ContinuousClock.Instant
    /// What the board was last sent. nil makes the next step send the list.
    private var sent: KeypadList?
    /// What has arrived of the current line.
    private var line = Data()
    private static let maxLineBytes = 8_192

    init(timings: KeypadTimings = KeypadTimings(), at now: ContinuousClock.Instant) {
        self.timings = timings
        startedAt = now
        nextDeadline = now
    }

    /// Takes bytes as they arrive and returns the messages they complete.
    mutating func receive(_ data: Data) -> [KeypadMessage] {
        var messages: [KeypadMessage] = []
        for byte in data {
            guard byte == UInt8(ascii: "\n") else {
                // One byte over the limit is kept, to remember that the line was too long.
                if line.count <= Self.maxLineBytes { line.append(byte) }
                continue
            }
            defer { line.removeAll() }
            guard line.count <= Self.maxLineBytes, let message = KeypadMessage(line: line) else { continue }
            if message == .hello {
                hasAnswered = true
                sent = nil  // it may have just restarted with empty keys
            }
            // A tap from before hello is left over from an earlier connection, or comes from a device that isn't the keypad.
            if hasAnswered { messages.append(message) }
        }
        return messages
    }

    /// What to do now, or nil to wait until `nextDeadline`.
    mutating func nextStep(showing list: KeypadList, at now: ContinuousClock.Instant) -> Step? {
        if hasAnswered {
            guard list != sent || now >= nextDeadline else { return nil }
            sent = list
            nextDeadline = now + timings.resendEvery
            return .sendList
        }
        if now >= startedAt + timings.giveUpAfter { return .giveUp }
        guard now >= nextDeadline else { return nil }
        nextDeadline = now + timings.askEvery
        return .askForHello
    }
}
