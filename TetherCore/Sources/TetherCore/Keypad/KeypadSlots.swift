/// Decides which key each row gets. A row keeps its key for as long as it lives, so keys don't move under the user's finger
/// (M12 plan, key decision 2).
public struct KeypadSlots: Sendable {
    public static let count = 9

    /// The id of the row on each key.
    private var ids: [String?] = Array(repeating: nil, count: count)

    public init() {}

    /// `rows` is in the notch's order, most urgent first, so a free key goes to the row that most needs the user.
    public mutating func place(_ rows: [KeypadRow]) -> KeypadList {
        let live = Set(rows.map(\.id))
        ids = ids.map { id in id.flatMap { live.contains($0) ? $0 : nil } }
        for row in rows where !ids.contains(row.id) {
            if let free = ids.firstIndex(of: nil) { ids[free] = row.id }
        }
        let keys = ids.map { id in rows.first { $0.id == id } }
        return KeypadList(keys: keys, more: rows.count - keys.count { $0 != nil })
    }
}
