import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ClaudeJSONValue")
struct ClaudeJSONValueTests {
    @Test("parses every JSON type and keeps booleans apart from numbers")
    func parsesTypes() throws {
        let json = #"{"s": "x", "n": 1.5, "i": 3, "t": true, "f": false, "z": null, "a": [1, "b"], "o": {"k": "v"}}"#

        let value = try ClaudeJSONValue.parse(Data(json.utf8))

        #expect(value["s"] == .string("x"))
        #expect(value["n"] == .number(1.5))
        #expect(value["i"] == .number(3))
        #expect(value["t"] == .bool(true))
        #expect(value["f"] == .bool(false))
        #expect(value["z"] == .null)
        #expect(value["a"]?[1] == .string("b"))
        #expect(value["o"]?["k"]?.stringValue == "v")
        #expect(value["missing"] == nil)
        #expect(value["a"]?[5] == nil)
        #expect(value["s"]?["k"] == nil)
    }

    @Test("round-trips through JSON unchanged, unicode and slashes included")
    func roundTrip() throws {
        let original: ClaudeJSONValue = [
            "text": "Sofá “KIVIK” 🛋️ https://www.ikea.com/pt/",
            "list": [1, 2.5, true, .null],
            "nested": ["empty": [:], "none": []],
        ]

        let data = try original.jsonData()
        let decoded = try ClaudeJSONValue.parse(data)

        #expect(decoded == original)
        #expect(String(decoding: data, as: UTF8.self).contains("https://www.ikea.com/pt/"), "slashes are not escaped")
    }

    @Test("encoding sorts keys, so equal requests give equal bytes (prompt caching)")
    func sortedKeys() throws {
        let value: ClaudeJSONValue = ["b": "1", "a": "2", "c": ["z": "1", "y": true]]

        let text = String(decoding: try value.jsonData(), as: UTF8.self)

        #expect(text == #"{"a":"2","b":"1","c":{"y":true,"z":"1"}}"#)
    }

    @Test("decodes into and encodes from Codable types")
    func codableBridge() throws {
        struct Point: Codable, Equatable { let x: Double; let label: String }

        let value = try ClaudeJSONValue(encoding: Point(x: 2, label: "p"))
        let point = try value.decoded(as: Point.self)

        #expect(value["label"] == .string("p"))
        #expect(point == Point(x: 2, label: "p"))
    }

    @Test("not JSON throws")
    func notJSON() {
        #expect(throws: (any Error).self) { try ClaudeJSONValue.parse(Data("<html>".utf8)) }
    }
}
