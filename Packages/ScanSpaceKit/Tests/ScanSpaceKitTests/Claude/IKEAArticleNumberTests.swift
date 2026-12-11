import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("IKEAArticleNumber")
struct IKEAArticleNumberTests {
    @Test("accepts eight digits with dots, spaces or dashes", arguments: [
        ("123.456.78", "123.456.78"),
        ("12345678", "123.456.78"),
        ("123 456 78", "123.456.78"),
        ("123-456-78", "123.456.78"),
        (" 002.638.50 ", "002.638.50"),
        ("1.2.3.4.5.6.7.8", "123.456.78"),
    ])
    func normalises(raw: String, expected: String) {
        #expect(IKEAArticleNumber.normalized(raw) == expected)
    }

    @Test("rejects the wrong digit count, letters and non-ASCII digits", arguments: [
        "", "1234567", "123456789", "12a45678", "S69440591", "123_456_78", "１２３４５６７８", "123.456.78\u{200B}",
    ])
    func rejects(raw: String) {
        #expect(IKEAArticleNumber.normalized(raw) == nil)
    }

    @Test("an article number has eight digits")
    func digitCount() {
        #expect(IKEAArticleNumber.digitCount == 8)
    }
}
