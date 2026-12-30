import Foundation
import Testing
@testable import ArpinoCore

@Suite("Reading JSON")
struct JSONParserTests {
    private func value(_ text: String) throws -> JSONValue { try JSONParser.parse(Data(text.utf8)).value }

    @Test("Every kind of value is read")
    func values() throws {
        #expect(try value(#"{ "a": [1, "two", true, false, null, {}, []], "b": { "c": -1.5e2 } }"#)
            == ["a": [1, "two", true, false, .null, [:], []], "b": ["c": -150]])
    }

    @Test("Comments, and a comma after a last value, can stand wherever space can")
    func commentsAndCommas() throws {
        #expect(try value("""
            // before
            /* { */ { // }
              "a" /* key */ : /* value */ [ 1 , /* two */ 2 , ] , // "b": 3
              /* several
                 lines */
            } // after
            """) == ["a": [1, 2]])
        #expect(try value(#"{ "a": "// no comment /* */" }"#) == ["a": "// no comment /* */"])
        #expect(try value("// lines of an old Mac\r{}") == [:])
    }

    @Test("A text can have every escape of JSON")
    func escapes() throws {
        #expect(try value(#""\"\\\/\b\f\n\r\t\u00e9\uD83D\uDE00""#) == "\"\\/\u{8}\u{C}\n\r\té😀")
    }

    @Test("Numbers keep all their digits, which a Double would round")
    func numbers() throws {
        #expect(try value("0.30000000000000000000001") != value("0.3"))
        #expect(try value("9007199254740993") != value("9007199254740992"))
        let digits = String(repeating: "9", count: 37)
        #expect(try value(digits + "1") != value(digits + "2"))
        for (text, same) in [("1.50", "1.5"), ("1e2", "100"), ("-0", "0"), ("25E-1", "2.5")] {
            #expect(try value(text) == value(same), "\(text)")
        }
    }

    @Test("What is written on one line reads as the same value")
    func line() throws {
        let value: JSONValue = [
            "text": "\"\\\n\u{1}é😀", "number": 0.1, "list": [1, true, .null], "object": ["empty": [:], "none": []],
        ]
        #expect(try self.value(value.line) == value)
        #expect((["step": 2, "wasd": true] as JSONValue).line == #"{ "step": 2, "wasd": true }"#)
    }

    @Test("Brackets can be 64 deep inside each other, and not deeper")
    func depth() throws {
        func nested(_ depth: Int) -> String {
            String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
        }
        #expect(throws: Never.self) { try value(nested(64)) }
        // The depth counts on each branch.
        #expect(throws: Never.self) { try value("[\(nested(63)), \(nested(63))]") }
        for depth in [65, 60_000] {
            #expect(throws: JSONParser.SyntaxError(
                offset: 64, message: "There are too many brackets inside each other.")
            ) { try value(nested(depth)) }
        }
    }

    @Test("Text that is not JSON gives the line, the column and the reason", arguments: [
        ("", 1, 1, "The file is empty."),
        (" \n\t", 1, 1, "The file is empty."),
        (#"{"nudge": {"step": 2}"#, 1, 22, "The file ends too early."),
        (#"{"nudge"#, 1, 8, "The file ends too early."),
        (#"{"nudge\"#, 1, 9, "The file ends too early."),
        ("{\n  nudge: {}\n}", 2, 3, "Expected a key in double quotes."),
        ("{\r\n  nudge: {}\r\n}", 2, 3, "Expected a key in double quotes."),
        ("{\r  nudge: {}\r}", 2, 3, "Expected a key in double quotes."),
        ("\u{FEFF}{'nudge': {}}", 1, 2, "Expected a key in double quotes."),
        ("{'nudge': {}}", 1, 2, "Expected a key in double quotes."),
        ("{\u{A0}\"nudge\": {}}", 1, 2, "Expected a key in double quotes."),
        ("{,}", 1, 2, "Expected a key in double quotes."),
        (#"{"nudge" {}}"#, 1, 10, "Expected a colon after the key."),
        ("{\n  \"nudge\": {}\n  \"grid\": {}\n}", 3, 3, "Expected a comma or }."),
        (#"{"a": ["b" "c"]}"#, 1, 12, "Expected a comma or ]."),
        (#"{"a": [1,, 2]}"#, 1, 10, "Expected a value."),
        (#"{"a": yes}"#, 1, 7, "Expected a value."),
        // One letter is one column, although it has two bytes.
        (#"{"ä": yes}"#, 1, 7, "Expected a value."),
        (#"{"a": .5}"#, 1, 7, "Expected a value."),
        (#"{"a": 01}"#, 1, 7, "JSON does not write numbers like this."),
        (#"{"a": 1.}"#, 1, 7, "JSON does not write numbers like this."),
        (#"{"a": 1e200}"#, 1, 7, "This number is too large or too small."),
        (#"{"a": 1e-200}"#, 1, 7, "This number is too large or too small."),
        // As a decimal number, this would be 100.
        (#"{"a": 100.000000000000000000000000000000000001}"#, 1, 7, "This number has too many digits."),
        ("{\"a\n\": 1}", 1, 4, "Expected a double quote at the end of the text."),
        (#"{"a": "\x"}"#, 1, 7, "This text has an escape that JSON does not have."),
        ("{\n  /* no end\n}", 2, 3, "This comment has no end."),
        ("{} {}", 1, 4, "Expected the end of the file."),
    ] as [(String, Int, Int, String)])
    func syntaxErrors(text: String, line: Int, column: Int, message: String) {
        let problems = SettingsDocument.problems(in: text)
        #expect(problems.map(\.message) == [message])
        #expect(problems.map(\.line) == [line] && problems.map(\.column) == [column])
        #expect(problems.map(\.place) == [nil])
    }

    @Test("The file must be UTF-8. Some editors begin it with a byte order mark, and that is fine")
    func encoding() throws {
        #expect(try JSONParser.parse(Data([0xEF, 0xBB, 0xBF]) + Data("{}".utf8)).value == [:])
        let utf16 = Data([0xFF, 0xFE]) + (try #require("{}".data(using: .utf16LittleEndian)))
        for data in [utf16, Data([0x7B, 0xFF, 0x7D])] {
            #expect(throws: JSONParser.SyntaxError(offset: 0, message: "The file is not UTF-8 text.")) {
                try JSONParser.parse(data)
            }
        }
    }

    @Test("A file that ends in the middle is refused, wherever it ends")
    func everyBeginning() throws {
        let file = Data(#"/* a */ { "ä\n": [1.5e2, "b", { "c": null, }], } // d"#.utf8)
        let end = try #require(file.lastIndex(of: UInt8(ascii: "}"))) + 1
        for length in 0..<end {
            #expect(throws: JSONParser.SyntaxError.self, "\(length)") { try JSONParser.parse(file.prefix(length)) }
        }
        for length in end...file.count where file.prefix(length).last != UInt8(ascii: "/") || length == file.count {
            #expect(throws: Never.self, "\(length)") { try JSONParser.parse(file.prefix(length)) }
        }
    }
}
