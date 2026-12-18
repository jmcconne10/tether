import Foundation
import Testing
@testable import TetherCore

@Suite struct OrderedJSONTests {
    @Test("A Claude-style settings file round-trips byte for byte, keeping key order")
    func roundTripKeepsKeyOrder() throws {
        // Keys deliberately out of alphabetical order. Written in JSON.stringify(v, null, 2) style.
        let text = """
        {
          "model": "opus",
          "hooks": {
            "Stop": [
              {
                "matcher": "",
                "hooks": [
                  {
                    "type": "command",
                    "command": "echo hi",
                    "timeout": 5
                  }
                ]
              }
            ]
          },
          "alwaysThinkingEnabled": true,
          "env": null
        }
        """
        #expect(try OrderedJSON.parse(text).printed() == text)
    }

    @Test("Strings decode every escape and print the way JSON.stringify does")
    func stringEscapesMatchJSONStringify() throws {
        // Source uses escapes JSON.stringify wouldn't (\/, uppercase hex, \u for ASCII, a surrogate pair).
        let source = #"["q\"\\\/\b\f\n\r\t\u0001\u001F\u007f é 😀   A"]"#
        // Verified with node 2026-12-17: JSON.stringify keeps "/", DEL, U+2028 and non-ASCII as-is, and uses
        // lowercase \u00xx for other control characters.
        let expected = "[\n  " + #""q\"\\/\b\f\n\r\t\u0001\u001f\#u{7f} é 😀 \#u{2028} A""# + "\n]"
        let value = try OrderedJSON.parse(source)
        #expect(value == .array([.string("q\"\\/\u{8}\u{c}\n\r\t\u{1}\u{1f}\u{7f} é 😀 \u{2028} A")]))
        #expect(value.printed() == expected)
    }

    @Test("Anything that isn't strict JSON is refused", arguments: [
        "", "   ", "{", #"{"a": 1,}"#, "[1,]", #"{"a" 1}"#, "{a: 1}", "{'a': 1}", "// c\n{}", "{} x", "[1 2]",
        "tru", "nul", "01", "1.", "-", "1e", "+1", ".5", "1.2.3", "--1", "0x10",
        "\"a\nb\"", #""\x""#, #""\u12""#, #""\u+abc""#, #""\ud83d""#, #""\ude00""#, "\"abc",
    ])
    func malformedInputThrows(text: String) {
        #expect(throws: OrderedJSONError.self) { try OrderedJSON.parse(text) }
    }

    @Test("Valid numbers keep their exact spelling", arguments: ["0", "-0", "5", "-12", "1.50", "1e3", "2.5E-07", "1E+2"])
    func numbersKeepSpelling(text: String) throws {
        #expect(try OrderedJSON.parse(text) == .number(text))
        #expect(try OrderedJSON.parse(text).printed() == text)
    }

    @Test("A document keeps its indentation and trailing newline", arguments: [
        "{\n  \"a\": [\n    1\n  ]\n}\n",       // Claude Code's style: 2 spaces, trailing newline
        "{\n    \"a\": [\n        1\n    ]\n}",  // 4 spaces, no trailing newline
        "{\n\t\"a\": {\n\t\t\"b\": true\n\t}\n}\n\n",
        "{}\n",
    ])
    func documentKeepsStyle(text: String) throws {
        let document = try OrderedJSONDocument(data: Data(text.utf8))
        #expect(String(decoding: document.data(), as: UTF8.self) == text)
    }

    @Test("A document that isn't UTF-8 is refused")
    func nonUTF8Refused() {
        #expect(throws: OrderedJSONError.self) { try OrderedJSONDocument(data: Data([0x7B, 0xFF, 0x7D])) }
    }
}
