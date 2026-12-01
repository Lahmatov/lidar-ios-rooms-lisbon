import Testing
@testable import ScanSpaceKit

@Suite("ScanNameValidator")
struct ScanNameValidatorTests {
    @Test(arguments: [
        ("Mug", "Mug"),
        ("  Mug  ", "Mug"),
        ("Coffee\nmug", "Coffee mug"),
        ("Кухня", "Кухня"),
        ("Living room 🛋️", "Living room 🛋️"),
    ])
    func normalizesValidNames(input: String, expected: String) throws {
        #expect(try ScanNameValidator.normalize(input) == expected)
        #expect(ScanNameValidator.isValid(input))
    }

    @Test(arguments: ["", " ", "\n", "\t\n "])
    func rejectsBlankNames(_ input: String) {
        #expect(throws: ScanStoreError.invalidName) { try ScanNameValidator.normalize(input) }
        #expect(!ScanNameValidator.isValid(input))
    }

    @Test func acceptsExactlyMaxLength() throws {
        let name = String(repeating: "a", count: ScanNameValidator.maxLength)
        #expect(try ScanNameValidator.normalize(name) == name)
    }

    @Test func rejectsLongerThanMaxLength() {
        let name = String(repeating: "a", count: ScanNameValidator.maxLength + 1)
        #expect(throws: ScanStoreError.nameTooLong(maxLength: ScanNameValidator.maxLength)) {
            try ScanNameValidator.normalize(name)
        }
    }

    @Test func lengthIsMeasuredAfterTrimming() throws {
        let core = String(repeating: "a", count: ScanNameValidator.maxLength)
        #expect(try ScanNameValidator.normalize("   \(core)   ") == core)
    }
}
