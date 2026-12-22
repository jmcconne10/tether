import Foundation

/// A JSON value that keeps object key order and the exact spelling of numbers, so Tether can edit another
/// tool's config file and write it back changed only where it meant to change it. Foundation's
/// `JSONSerialization` reorders keys and reformats numbers, which would break "Undo restores the file exactly"
/// (CLAUDE.md decision 6).
public indirect enum OrderedJSON: Sendable, Equatable {
    case object([Member])
    case array([OrderedJSON])
    case string(String)
    /// The number as written in the source, e.g. "5", "1.50", "1e3". Never re-formatted.
    case number(String)
    case bool(Bool)
    case null

    public struct Member: Sendable, Equatable {
        public var key: String
        public var value: OrderedJSON

        public init(_ key: String, _ value: OrderedJSON) {
            self.key = key
            self.value = value
        }
    }
}

public enum OrderedJSONError: Error, Equatable {
    /// The text isn't valid JSON. `offset` is the UTF-8 byte where parsing stopped.
    case invalid(offset: Int)
}

extension OrderedJSON {
    /// Parses strict JSON (RFC 8259). Throws on anything else, including comments and trailing commas,
    /// because the installer must refuse a file it can't read exactly (CLAUDE.md decision 6). Also throws on JSON nested
    /// deeper than `JSONNesting.limit`, which could overflow the stack.
    public static func parse(_ text: String) throws -> OrderedJSON {
        var parser = Parser(bytes: Array(text.utf8))
        guard !JSONNesting.exceeds(JSONNesting.limit, in: parser.bytes) else { throw OrderedJSONError.invalid(offset: 0) }
        parser.skipWhitespace()
        let value = try parser.parseValue()
        parser.skipWhitespace()
        guard parser.atEnd else { throw OrderedJSONError.invalid(offset: parser.index) }
        return value
    }

    /// Prints like JavaScript's `JSON.stringify(value, null, indent)`, which is how Claude Code writes
    /// settings.json.
    public func printed(indent: String = "  ") -> String {
        var out = ""
        print(into: &out, indent: indent, level: 0)
        return out
    }

    private func print(into out: inout String, indent: String, level: Int) {
        switch self {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .number(let n): out += n
        case .string(let s): Self.printString(s, into: &out)
        case .array(let items):
            guard !items.isEmpty else { out += "[]"; return }
            let inner = String(repeating: indent, count: level + 1)
            out += "[\n"
            for (i, item) in items.enumerated() {
                out += inner
                item.print(into: &out, indent: indent, level: level + 1)
                out += i < items.count - 1 ? ",\n" : "\n"
            }
            out += String(repeating: indent, count: level) + "]"
        case .object(let members):
            guard !members.isEmpty else { out += "{}"; return }
            let inner = String(repeating: indent, count: level + 1)
            out += "{\n"
            for (i, member) in members.enumerated() {
                out += inner
                Self.printString(member.key, into: &out)
                out += ": "
                member.value.print(into: &out, indent: indent, level: level + 1)
                out += i < members.count - 1 ? ",\n" : "\n"
            }
            out += String(repeating: indent, count: level) + "}"
        }
    }

    /// Escapes exactly as `JSON.stringify` does: `"` and `\\`, the short forms for \\b \\f \\n \\r \\t,
    /// lowercase `\\u00xx` for other control characters, and everything else (including "/", DEL and
    /// non-ASCII) as-is.
    private static func printString(_ s: String, into out: inout String) {
        out += "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{8}": out += "\\b"
            case "\u{c}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where scalar.value < 0x20:
                let hex = String(scalar.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
    }
}

/// A byte-level recursive-descent parser over UTF-8.
private struct Parser {
    let bytes: [UInt8]
    var index = 0

    var atEnd: Bool { index >= bytes.count }

    private func fail() -> OrderedJSONError { .invalid(offset: index) }

    mutating func skipWhitespace() {
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
    }

    mutating func parseValue() throws -> OrderedJSON {
        guard index < bytes.count else { throw fail() }
        switch bytes[index] {
        case UInt8(ascii: "{"): return try parseObject()
        case UInt8(ascii: "["): return try parseArray()
        case UInt8(ascii: "\""): return .string(try parseString())
        case UInt8(ascii: "t"): try expect("true"); return .bool(true)
        case UInt8(ascii: "f"): try expect("false"); return .bool(false)
        case UInt8(ascii: "n"): try expect("null"); return .null
        default: return .number(try parseNumber())
        }
    }

    private mutating func expect(_ word: String) throws {
        for b in word.utf8 {
            guard index < bytes.count, bytes[index] == b else { throw fail() }
            index += 1
        }
    }

    private mutating func parseObject() throws -> OrderedJSON {
        index += 1  // {
        var members: [OrderedJSON.Member] = []
        skipWhitespace()
        if index < bytes.count, bytes[index] == UInt8(ascii: "}") { index += 1; return .object([]) }
        while true {
            skipWhitespace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { throw fail() }
            let key = try parseString()
            skipWhitespace()
            try expect(":")
            skipWhitespace()
            members.append(.init(key, try parseValue()))
            skipWhitespace()
            guard index < bytes.count else { throw fail() }
            if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
            if bytes[index] == UInt8(ascii: "}") { index += 1; return .object(members) }
            throw fail()
        }
    }

    private mutating func parseArray() throws -> OrderedJSON {
        index += 1  // [
        var items: [OrderedJSON] = []
        skipWhitespace()
        if index < bytes.count, bytes[index] == UInt8(ascii: "]") { index += 1; return .array([]) }
        while true {
            skipWhitespace()
            items.append(try parseValue())
            skipWhitespace()
            guard index < bytes.count else { throw fail() }
            if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
            if bytes[index] == UInt8(ascii: "]") { index += 1; return .array(items) }
            throw fail()
        }
    }

    private mutating func parseString() throws -> String {
        index += 1  // opening quote
        var scalars = String.UnicodeScalarView()
        var runStart = index
        // Copies the run of plain bytes since the last escape. Plain bytes are valid UTF-8 because the input
        // came from a Swift String.
        func flush(_ end: Int) {
            scalars.append(contentsOf: String(decoding: bytes[runStart..<end], as: UTF8.self).unicodeScalars)
        }
        while true {
            guard index < bytes.count else { throw fail() }
            let b = bytes[index]
            if b == UInt8(ascii: "\"") {
                flush(index)
                index += 1
                return String(scalars)
            }
            guard b >= 0x20 else { throw fail() }  // raw control characters aren't allowed in JSON strings
            guard b == UInt8(ascii: "\\") else { index += 1; continue }
            flush(index)
            index += 1
            guard index < bytes.count else { throw fail() }
            let e = bytes[index]
            index += 1
            switch e {
            case UInt8(ascii: "\""): scalars.append("\"")
            case UInt8(ascii: "\\"): scalars.append("\\")
            case UInt8(ascii: "/"): scalars.append("/")
            case UInt8(ascii: "b"): scalars.append("\u{8}")
            case UInt8(ascii: "f"): scalars.append("\u{c}")
            case UInt8(ascii: "n"): scalars.append("\n")
            case UInt8(ascii: "r"): scalars.append("\r")
            case UInt8(ascii: "t"): scalars.append("\t")
            case UInt8(ascii: "u"):
                var unit = try parseHex4()
                // A high surrogate must be followed by \\u and a low surrogate; together they make one scalar.
                if (0xD800...0xDBFF).contains(unit) {
                    try expect("\\u")
                    let low = try parseHex4()
                    guard (0xDC00...0xDFFF).contains(low) else { throw fail() }
                    unit = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
                }
                guard let scalar = Unicode.Scalar(unit) else { throw fail() }  // lone surrogate
                scalars.append(scalar)
            default: throw fail()
            }
            runStart = index
        }
    }

    private mutating func parseHex4() throws -> UInt32 {
        // Check the digits ourselves: UInt32(_:radix:) would also accept a leading "+" or "-".
        guard index + 4 <= bytes.count,
              bytes[index..<index + 4].allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 | 0x20 >= 0x61 && $0 | 0x20 <= 0x66) }),
              let value = UInt32(String(decoding: bytes[index..<index + 4], as: UTF8.self), radix: 16)
        else { throw fail() }
        index += 4
        return value
    }

    /// RFC 8259 number grammar: `-? (0 | [1-9][0-9]*) (. [0-9]+)? ([eE] [+-]? [0-9]+)?`.
    private mutating func parseNumber() throws -> String {
        let start = index
        if peek(UInt8(ascii: "-")) { index += 1 }
        if peek(UInt8(ascii: "0")) {
            index += 1
        } else {
            guard digits() > 0 else { throw fail() }
        }
        if peek(UInt8(ascii: ".")) {
            index += 1
            guard digits() > 0 else { throw fail() }
        }
        if peek(UInt8(ascii: "e")) || peek(UInt8(ascii: "E")) {
            index += 1
            if peek(UInt8(ascii: "+")) || peek(UInt8(ascii: "-")) { index += 1 }
            guard digits() > 0 else { throw fail() }
        }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    private func peek(_ b: UInt8) -> Bool { index < bytes.count && bytes[index] == b }

    /// Consumes ASCII digits and returns how many.
    private mutating func digits() -> Int {
        let start = index
        while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) { index += 1 }
        return index - start
    }
}

/// A JSON file's value plus the formatting needed to write it back the way it was: the indent unit and
/// whatever whitespace followed the value (usually one newline).
public struct OrderedJSONDocument: Sendable, Equatable {
    public var value: OrderedJSON
    public var indent: String
    public var trailing: String

    public init(value: OrderedJSON, indent: String = "  ", trailing: String = "\n") {
        self.value = value
        self.indent = indent
        self.trailing = trailing
    }

    /// Parses a file. Throws if it isn't valid UTF-8 or strict JSON (a byte-order mark counts as invalid,
    /// as it does for `JSON.parse`).
    public init(data: Data) throws {
        guard let text = String(validating: data, as: UTF8.self) else { throw OrderedJSONError.invalid(offset: 0) }
        value = try OrderedJSON.parse(text)
        // The indent unit is the leading whitespace of the second line, the first nested line in
        // JSON.stringify output. Single-line files fall back to 2 spaces.
        let lines = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
        let second = lines.count > 1 ? lines[1] : ""
        let unit = second.prefix { $0 == " " || $0 == "\t" }
        indent = unit.isEmpty ? "  " : String(unit)
        // parse() succeeded, so everything after the last non-whitespace character is the trailing whitespace.
        let body = text.reversed().drop { $0.isWhitespace }
        trailing = String(text.suffix(text.count - body.count))
    }

    public func data() -> Data { Data((value.printed(indent: indent) + trailing).utf8) }
}

extension OrderedJSON {
    /// An object's value for `key`, or nil (also nil when this isn't an object). With duplicate keys the last
    /// one wins, as in `JSON.parse`. Setting replaces the value in place, keeping its position; a new key is
    /// appended; setting nil removes every member with that key. Setting on a non-object does nothing.
    public subscript(key: String) -> OrderedJSON? {
        get {
            guard case .object(let members) = self else { return nil }
            return members.last { $0.key == key }?.value
        }
        set {
            guard case .object(var members) = self else { return }
            if let newValue {
                if let index = members.lastIndex(where: { $0.key == key }) {
                    members[index].value = newValue
                } else {
                    members.append(.init(key, newValue))
                }
            } else {
                members.removeAll { $0.key == key }
            }
            self = .object(members)
        }
    }
}
