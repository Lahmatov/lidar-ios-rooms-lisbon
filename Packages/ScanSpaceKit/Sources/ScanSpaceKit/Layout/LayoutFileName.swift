import Foundation

/// Layout names and the file names derived from them.
public enum LayoutFileName {
    /// Upper bound for a file name in UTF-8 bytes (HFS+/APFS allow 255).
    public static let maxFileNameBytes = 200
    public static let fileExtension = "json"

    /// The display name as stored: newlines become spaces, trimmed.
    /// - Throws: `LayoutError.invalidName` when nothing is left,
    ///   `.nameTooLong` above `LayoutLimits.maxNameLength` characters.
    public static func normalizedName(_ raw: String) throws -> String {
        let name = raw
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LayoutError.invalidName }
        guard name.count <= LayoutLimits.maxNameLength else {
            throw LayoutError.nameTooLong(maxLength: LayoutLimits.maxNameLength)
        }
        return name
    }

    /// A safe file name (`<name>.json`) for a display name: path separators, `: * ? " < > |`
    /// and control characters become `-`, leading dots are dropped and the length is capped.
    /// - Throws: the `normalizedName` errors, and `.invalidName` when nothing usable is left.
    public static func fileName(for name: String) throws -> String {
        let normalized = try normalizedName(name)
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|")
            .union(.controlCharacters)
            .union(.newlines)
        let scalars = normalized.unicodeScalars.map { forbidden.contains($0) ? "-" : Character($0) }
        var base = String(scalars).trimmingCharacters(in: .whitespaces)
        // A leading dot would hide the file in Files/Finder.
        while base.hasPrefix(".") { base.removeFirst() }
        base = base.trimmingCharacters(in: .whitespaces)

        let tail = ".\(fileExtension)"
        let budget = maxFileNameBytes - tail.utf8.count
        while base.utf8.count > budget { base.removeLast() }
        base = base.trimmingCharacters(in: .whitespaces)
        guard !base.isEmpty else { throw LayoutError.invalidName }
        return base + tail
    }

    /// `true` when two names are the same layout: equal without case, or the same file
    /// name (also compared without case, as the volume may not tell them apart).
    public static func isSameLayout(_ first: String, _ second: String) -> Bool {
        if first.compare(second, options: .caseInsensitive) == .orderedSame { return true }
        guard let firstFile = try? fileName(for: first), let secondFile = try? fileName(for: second) else {
            return false
        }
        return firstFile.compare(secondFile, options: .caseInsensitive) == .orderedSame
    }
}
