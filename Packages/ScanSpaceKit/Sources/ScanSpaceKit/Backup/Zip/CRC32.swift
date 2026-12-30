import Foundation

/// CRC-32 as ZIP uses it (IEEE 802.3, reflected polynomial `0xEDB88320`).
///
/// It finds damage in an entry; it is no protection against someone who changes a file on
/// purpose. The manifest adds SHA-256 (`BackupSHA256`).
public enum CRC32 {
    private static let polynomial: UInt32 = 0xEDB8_8320

    /// The remainder of every byte value, built once on first use.
    private static let table: [UInt32] = (0..<256).map { (index: Int) -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) == 1 ? (value >> 1) ^ polynomial : value >> 1
        }
        return value
    }

    /// The CRC-32 of `data`; 0 for empty data.
    public static func checksum(_ data: Data) -> UInt32 {
        update(0, with: data)
    }

    /// Continues a checksum. Takes and returns the finished value, so
    /// `update(update(0, with: a), with: b)` is the checksum of `a` followed by `b`.
    /// Start with 0.
    public static func update(_ crc: UInt32, with data: Data) -> UInt32 {
        var value = ~crc
        table.withUnsafeBufferPointer { (remainders: UnsafeBufferPointer<UInt32>) in
            data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                for byte in bytes {
                    let index = Int((value ^ UInt32(byte)) & 0xFF)
                    value = (value >> 8) ^ remainders[index]
                }
            }
        }
        return ~value
    }
}
