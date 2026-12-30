import Testing
@testable import ScanSpaceKit

@Suite("StableHash")
struct StableHashTests {
    @Test func knownFNV1aVectors() {
        #expect(StableHash.fnv1a64("") == 0xcbf2_9ce4_8422_2325)
        #expect(StableHash.fnv1a64("a") == 0xaf63_dc4c_8601_ec8c)
        #expect(StableHash.fnv1a64("foobar") == 0x8594_4171_f739_67e8)
    }

    @Test func hexIsSixteenLowerCaseDigits() {
        #expect(StableHash.hex("") == "cbf29ce484222325")
        #expect(StableHash.hex("a") == "af63dc4c8601ec8c")
        for text in ["", "a", "kitchen", "😀", String(repeating: "x", count: 1_000)] {
            let hex = StableHash.hex(text)
            #expect(hex.count == 16)
            #expect(hex.allSatisfy { "0123456789abcdef".contains($0) })
        }
    }

    @Test func smallValuesArePaddedWithZeros() {
        // The padding branch: any hash below 2^60 has a leading zero digit; find one.
        var padded: String?
        for index in 0..<2_000 {
            let hex = StableHash.hex("probe-\(index)-pad")
            if hex.hasPrefix("0") { padded = hex; break }
        }
        #expect(padded?.count == 16)
    }

    @Test func differentInputsDiffer() {
        #expect(StableHash.fnv1a64("a") != StableHash.fnv1a64("b"))
        #expect(StableHash.hex("ab") != StableHash.hex("ba"))
    }
}
