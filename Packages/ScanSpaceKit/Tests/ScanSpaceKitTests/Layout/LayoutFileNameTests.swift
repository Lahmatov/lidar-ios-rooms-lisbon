import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutFileName")
struct LayoutFileNameTests {
    @Test("normalizedName trims and joins lines")
    func normalized() throws {
        #expect(try LayoutFileName.normalizedName("  Living\nroom  ") == "Living room")
    }

    @Test("empty names are invalid", arguments: ["", "   ", "\n\t "])
    func empty(name: String) {
        #expect(throws: LayoutError.invalidName) { try LayoutFileName.normalizedName(name) }
        #expect(throws: LayoutError.invalidName) { try LayoutFileName.fileName(for: name) }
    }

    @Test("the length limit is in characters")
    func length() throws {
        let limit = String(repeating: "é", count: LayoutLimits.maxNameLength)

        #expect(try LayoutFileName.normalizedName(limit) == limit)
        #expect(throws: LayoutError.nameTooLong(maxLength: LayoutLimits.maxNameLength)) {
            try LayoutFileName.normalizedName(limit + "x")
        }
    }

    @Test("a plain name gets the json extension")
    func plain() throws {
        #expect(try LayoutFileName.fileName(for: "Layout 1") == "Layout 1.json")
    }

    @Test("forbidden characters become dashes")
    func forbidden() throws {
        #expect(try LayoutFileName.fileName(for: "a/b\\c:d*e?f\"g<h>i|j") == "a-b-c-d-e-f-g-h-i-j.json")
        #expect(try LayoutFileName.fileName(for: "tab\there") == "tab-here.json")
    }

    @Test("path traversal cannot escape the folder")
    func traversal() throws {
        let name = try LayoutFileName.fileName(for: "../../etc/passwd")

        #expect(name == "-..-etc-passwd.json")
    }

    @Test("leading dots are stripped")
    func dots() throws {
        #expect(try LayoutFileName.fileName(for: "..hidden") == "hidden.json")
    }

    @Test("a name of only dots has no usable file name")
    func onlyDots() {
        #expect(throws: LayoutError.invalidName) { try LayoutFileName.fileName(for: "...") }
    }

    @Test("emoji and non-Latin names are kept")
    func unicode() throws {
        #expect(try LayoutFileName.fileName(for: "Sala 🛋️ Lisboa") == "Sala 🛋️ Lisboa.json")
        #expect(try LayoutFileName.fileName(for: "Квартира") == "Квартира.json")
    }

    @Test("the file name is capped in UTF-8 bytes")
    func cap() throws {
        let name = String(repeating: "🛋", count: LayoutLimits.maxNameLength)

        let fileName = try LayoutFileName.fileName(for: name)

        #expect(fileName.utf8.count <= LayoutFileName.maxFileNameBytes)
        #expect(fileName.hasSuffix(".json"))
    }

    @Test("names are the same layout when equal without case or mapping to the same file")
    func sameLayout() {
        #expect(LayoutFileName.isSameLayout("Layout 1", "layout 1"))
        #expect(LayoutFileName.isSameLayout("a/b", "a:b"))
        #expect(LayoutFileName.isSameLayout("..x", "x"))
        #expect(!LayoutFileName.isSameLayout("Layout 1", "Layout 2"))
    }
}
