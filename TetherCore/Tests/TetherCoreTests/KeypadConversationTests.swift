import Foundation
import Testing
@testable import TetherCore

/// docs/protocol.md §5, "The conversation".
@Suite struct KeypadConversationTests {
    private let start = ContinuousClock.now
    private let empty = KeypadList(keys: [], more: 0)
    private let hello = Data("{\"v\":1,\"type\":\"hello\"}\n".utf8)

    private func list(_ state: SessionState) -> KeypadList { KeypadList(keys: [makeRow("a", state: state)], more: 0) }

    /// A conversation with a board that answered at `start` and got the list.
    private func connected(showing list: KeypadList) -> KeypadConversation {
        var talk = KeypadConversation(at: start)
        _ = talk.nextStep(showing: list, at: start)
        _ = talk.receive(hello)
        #expect(talk.nextStep(showing: list, at: start) == .sendList)
        return talk
    }

    @Test("It asks for hello once a second, never sends the list unanswered, and gives up after 10 s")
    func unanswered() {
        var talk = KeypadConversation(at: start)
        var steps: [KeypadConversation.Step?] = []
        for tenths in 0...100 { steps.append(talk.nextStep(showing: list(.working), at: start + .milliseconds(tenths * 100))) }
        #expect(steps[0] == .askForHello)
        #expect(steps[5] == nil)
        #expect(steps[10] == .askForHello)
        #expect(steps.count { $0 == .askForHello } == 10)
        #expect(!steps.contains(.sendList))
        #expect(steps[100] == .giveUp)
    }

    @Test("Once the board says hello it gets the list, then again only on a change or after 5 s")
    func sendsOnChange() {
        var talk = connected(showing: list(.working))
        #expect(talk.hasAnswered)
        #expect(talk.nextStep(showing: list(.working), at: start + .seconds(1)) == nil)
        #expect(talk.nextStep(showing: list(.needsInput), at: start + .seconds(2)) == .sendList)
        #expect(talk.nextStep(showing: list(.needsInput), at: start + .seconds(6)) == nil)
        #expect(talk.nextStep(showing: list(.needsInput), at: start + .seconds(7)) == .sendList)
        #expect(talk.nextStep(showing: list(.needsInput), at: start + .seconds(60)) == .sendList)
    }

    @Test("Another hello, as after the board restarts, gets the list at once")
    func helloAgain() {
        var talk = connected(showing: empty)
        #expect(talk.receive(hello) == [.hello])
        #expect(talk.nextStep(showing: empty, at: start + .seconds(1)) == .sendList)
        #expect(talk.nextStep(showing: empty, at: start + .seconds(1)) == nil)
    }

    @Test("Lines split across reads are joined, several in one read are all taken, and startup text is skipped")
    func lines() {
        var talk = KeypadConversation(at: start)
        #expect(talk.receive(Data("ESP-ROM:esp32s3\r\n{\"v\":1,\"ty".utf8)) == [])
        #expect(!talk.hasAnswered)
        #expect(talk.receive(Data("pe\":\"hello\"}\n{\"type\":\"open\",\"id\":\"x\"}\n{\"type\"".utf8)) == [.hello, .open(id: "x")])
        #expect(talk.hasAnswered)
    }

    @Test("A tap from before hello is dropped, even when both arrive in one read; a tap after it counts")
    func earlyTap() {
        let tap = Data("{\"type\":\"open\",\"id\":\"x\"}\n".utf8)
        var talk = KeypadConversation(at: start)
        #expect(talk.receive(tap) == [])
        #expect(talk.receive(tap + hello + tap) == [.hello, .open(id: "x")])
    }

    @Test("A device that never ends its line is dropped up to the next newline, not collected forever")
    func endlessLine() {
        var talk = KeypadConversation(at: start)
        for _ in 0..<100 { _ = talk.receive(Data(repeating: UInt8(ascii: " "), count: 1_000)) }
        // Without the limit this would be a valid hello with 100,000 spaces before it.
        #expect(talk.receive(hello) == [])
        #expect(talk.receive(hello) == [.hello])
    }

    @Test("It says when to look again: the next ask, or the next resend")
    func deadlines() {
        var talk = KeypadConversation(at: start)
        _ = talk.nextStep(showing: empty, at: start)
        #expect(talk.nextDeadline == start + .seconds(1))
        talk = connected(showing: empty)
        #expect(talk.nextDeadline == start + .seconds(5))
    }
}
