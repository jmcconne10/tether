import Foundation
import Testing
@testable import TetherCore

func makeRow(_ id: String, name: String = "demo", agent: String = "Claude Code", state: SessionState = .working,
             isGuess: Bool = false, since: Date = Date(timeIntervalSince1970: 1_000)) -> KeypadRow {
    KeypadRow(id: id, name: name, agent: agent, state: state, isGuess: isGuess, since: since)
}

/// Rows come in the notch's order, most urgent first (SessionStore.sortedSessions).
@Suite struct KeypadSlotsTests {
    private func ids(_ list: KeypadList) -> [String?] { list.keys.map { $0?.id } }

    @Test("A row keeps its key when the notch's order changes")
    func keepsKey() {
        var slots = KeypadSlots()
        #expect(ids(slots.place([makeRow("a"), makeRow("b")])).prefix(3) == ["a", "b", nil])
        let list = slots.place([makeRow("b", state: .needsInput), makeRow("a")])
        #expect(ids(list).prefix(3) == ["a", "b", nil])
        #expect(list.keys[1]?.state == .needsInput)
    }

    @Test("A row that goes away empties its key without moving the others, and a new row takes the lowest free key")
    func freedKey() {
        var slots = KeypadSlots()
        _ = slots.place([makeRow("a"), makeRow("b"), makeRow("c")])
        #expect(ids(slots.place([makeRow("a"), makeRow("c")])).prefix(4) == ["a", nil, "c", nil])
        #expect(ids(slots.place([makeRow("new"), makeRow("a"), makeRow("c")])).prefix(4) == ["a", "new", "c", nil])
    }

    @Test("Rows past nine are counted, and a key that frees up goes to the hidden row that most needs the user")
    func overflow() {
        var slots = KeypadSlots()
        let nine = (1...9).map { makeRow("\($0)") }
        let full = slots.place(nine + [makeRow("x"), makeRow("y")])
        #expect(ids(full) == ["1", "2", "3", "4", "5", "6", "7", "8", "9"])
        #expect(full.more == 2)
        // "y" now needs the user, so the notch lists it first. Row 4 ends.
        let next = slots.place([makeRow("y", state: .needsPermission)] + nine.filter { $0.id != "4" } + [makeRow("x")])
        #expect(ids(next) == ["1", "2", "3", "y", "5", "6", "7", "8", "9"])
        #expect(next.more == 1)
    }
}
