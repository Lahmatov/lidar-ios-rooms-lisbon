import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("CRC32")
struct CRC32Tests {
    @Test func emptyDataHasChecksumZero() {
        #expect(CRC32.checksum(Data()) == 0)
    }

    @Test func matchesPublishedVectors() {
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
        #expect(CRC32.checksum(Data("a".utf8)) == 0xE8B7_BE43)
    }

    @Test func coversEveryByteValue() {
        // Value from zlib's crc32.
        #expect(CRC32.checksum(Data((0..<256).map { UInt8($0) })) == 0x2905_8C73)
    }

    @Test func updateContinuesAFinishedValue() {
        let first = CRC32.update(0, with: Data("1234".utf8))
        let both = CRC32.update(first, with: Data("56789".utf8))
        #expect(both == 0xCBF4_3926)
    }

    @Test func updateWithEmptyDataChangesNothing() {
        #expect(CRC32.update(0xCBF4_3926, with: Data()) == 0xCBF4_3926)
    }

    @Test func readsASliceFromItsOwnStart() {
        let slice = Data("xx123456789yy".utf8).dropFirst(2).dropLast(2)
        #expect(CRC32.checksum(slice) == 0xCBF4_3926)
    }

    @Test func oneFlippedBitChangesTheChecksum() {
        #expect(CRC32.checksum(Data([0x00, 0x01])) != CRC32.checksum(Data([0x00, 0x00])))
    }
}
