import Foundation

/// How deeply JSON may nest. Parsers call themselves once per level, so without a limit a deeply nested document
/// overflows the stack and crashes the process, and a crash can't be caught.
enum JSONNesting {
    /// Far deeper than any real hook payload or settings file, and well within a background queue's 512 KB stack.
    static let limit = 128

    /// True if arrays and objects nest deeper than `limit`. Doesn't recurse, so it's safe on any input.
    static func exceeds(_ limit: Int, in bytes: some Sequence<UInt8>) -> Bool {
        var depth = 0, inString = false, escaped = false
        for byte in bytes {
            if inString {
                if escaped { escaped = false }
                else if byte == UInt8(ascii: "\\") { escaped = true }
                else if byte == UInt8(ascii: "\"") { inString = false }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "["), UInt8(ascii: "{"):
                depth += 1
                if depth > limit { return true }
            case UInt8(ascii: "]"), UInt8(ascii: "}"): depth -= 1
            default: break
            }
        }
        return false
    }
}
