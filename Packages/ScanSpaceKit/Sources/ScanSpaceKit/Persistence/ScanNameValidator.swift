import Foundation

/// Normalises and validates user-entered scan names.
public enum ScanNameValidator {
    public static let maxLength = 100

    /// Trims whitespace/newlines, collapses internal newlines to spaces and
    /// enforces a non-empty name of at most `maxLength` characters.
    public static func normalize(_ raw: String) throws -> String {
        let singleLine = raw
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { throw ScanStoreError.invalidName }
        guard singleLine.count <= maxLength else { throw ScanStoreError.nameTooLong(maxLength: maxLength) }
        return singleLine
    }

    public static func isValid(_ raw: String) -> Bool {
        (try? normalize(raw)) != nil
    }
}
