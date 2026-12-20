import Foundation
import Testing
@testable import TetherCore

// Rules from the M9 plan, decision 8, and the step 1 measurements (docs/research.md §3.4).
@Suite struct SessionRequestTests {
    func request(_ detail: String = "ls") -> TetherEvent.Request {
        .init(id: UUID(), options: [.allow, .deny], detail: detail)
    }

    func asking(_ request: TetherEvent.Request, _ input: String = "ls") -> TetherEvent {
        makeEvent(.attentionPermission, tool: .init(name: "Bash"), request: request,
                  toolInput: .object(["command": .string(input)]))
    }

    @Test("An open request is on the session until it's answered, and then the session is working")
    func answeringClosesRequest() {
        let ask = request()
        let waiting = Session(first: asking(ask))
        #expect(waiting.openRequests.map(\.id) == [ask.id])
        let answered = waiting.answering(ask.id, at: .now)
        #expect(answered.openRequests.isEmpty)
        #expect(answered.state == .working)
    }

    func finished(_ input: String) -> TetherEvent {
        makeEvent(.toolFinished, tool: .init(name: "Bash"), toolInput: .object(["command": .string(input)]))
    }

    // "Yes" in the terminal doesn't end the hook, so the finished tool is the only sign of it.
    @Test("The tool finishing closes its request; another tool finishing leaves it open and needing permission")
    func finishedToolClosesItsOwnRequest() {
        let waiting = Session(first: asking(request(), "ls"))
        let other = waiting.applying(finished("pwd"))
        #expect(other.openRequests.count == 1)
        #expect(other.state == .needsPermission)
        let done = other.applying(finished("ls"))
        #expect(done.openRequests.isEmpty)
        #expect(done.state == .working)
    }

    @Test("With two requests open, answering one leaves the session needing permission")
    func secondRequestStaysOpen() {
        let first = request("ls"), second = request("pwd")
        let session = Session(first: asking(first, "ls")).applying(asking(second, "pwd")).answering(first.id, at: .now)
        #expect(session.openRequests.map(\.id) == [second.id])
        #expect(session.state == .needsPermission)
    }

    @Test("The turn ending or a new prompt closes every request", arguments: [
        (TetherEvent.Kind.turnStarted, SessionState.working), (.turnInterrupted, .idle),
        (.turnFinished, .finished(error: nil)), (.sessionStarted, .idle),
    ])
    func endOfTurnCloses(kind: TetherEvent.Kind, state: SessionState) {
        let session = Session(first: asking(request())).applying(makeEvent(kind))
        #expect(session.openRequests.isEmpty)
        #expect(session.state == state)
    }

    @Test("A turn that ends with a subagent still working keeps that subagent's request")
    func backgroundRequestSurvivesStop() {
        let session = Session(first: asking(request()))
            .applying(makeEvent(.turnFinished, outcome: .init(backgroundWork: true)))
        #expect(session.openRequests.count == 1)
        #expect(session.state == .needsPermission)
    }

    @Test("When Tether stops waiting, the buttons go but the session still needs permission: the terminal is still asking")
    func closedRequestStillNeedsPermission() {
        let ask = request()
        let session = Session(first: asking(ask)).closingRequest(ask.id)
        #expect(session.openRequests.isEmpty)
        #expect(session.state == .needsPermission)
    }
}
