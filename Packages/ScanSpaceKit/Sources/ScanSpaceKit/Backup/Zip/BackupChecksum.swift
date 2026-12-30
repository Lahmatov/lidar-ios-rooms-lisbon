import CryptoKit
import Foundation

// The ONLY file of the package that imports CryptoKit (docs/adr/0007, decision 3). A
// backup can be the only copy of several GB that travel through cloud folders and USB
// sticks, so the manifest carries a SHA-256 per file. CryptoKit is a system framework on
// both package platforms and hashes in hardware; a SHA-256 of our own would be several
// times slower on that much data. Keeping it behind `BackupSHA256` leaves the rest of the
// package free of the import.

/// SHA-256 of data that arrives in chunks. It detects damage; it does not prove who made
/// an archive.
public struct BackupSHA256 {
    private var hasher = SHA256()

    public init() {}

    public mutating func update(_ data: Data) {
        hasher.update(data: data)
    }

    /// The digest of everything passed to `update(_:)` so far: 64 lower-case hexadecimal
    /// digits, the form `BackupFileEntry.sha256` uses.
    public func finalizedHex() -> String {
        let digits = Array("0123456789abcdef".utf8)
        var text: [UInt8] = []
        for byte in hasher.finalize() {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: text, as: UTF8.self)
    }
}
