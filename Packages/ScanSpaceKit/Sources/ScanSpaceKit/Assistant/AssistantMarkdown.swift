import Foundation

/// Splits a model answer into headings, list items and paragraphs with bold spans.
///
/// Deliberately tiny: the text is untrusted, so links, images, code, HTML and tables stay
/// literal text and nothing in the result can become tappable or executable.
public enum AssistantMarkdown {
    private static let bulletMarkers = ["- ", "* ", "• "]
    private static let boldMarker = "**"
    private static let maxNumberDigits = 6

    public static func blocks(from text: String) -> [AssistantTextBlock] {
        let source = cleaned(text)
        var blocks: [AssistantTextBlock] = []
        var paragraph: [String] = []

        func append(_ kind: AssistantTextBlock.Kind, _ content: String) {
            let parts = spans(from: content)
            guard !parts.isEmpty else { return }
            blocks.append(AssistantTextBlock(id: blocks.count, kind: kind, spans: parts))
        }
        func flushParagraph() {
            if !paragraph.isEmpty { append(.paragraph, paragraph.joined(separator: " ")) }
            paragraph.removeAll()
        }

        for rawLine in source.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushParagraph()
            } else if case let (level, content)? = heading(in: line) {
                flushParagraph()
                append(.heading(level: level), content)
            } else if let content = bullet(in: line) {
                flushParagraph()
                append(.bullet, content)
            } else if case let (number, content)? = numbered(in: line) {
                flushParagraph()
                append(.numbered(number), content)
            } else {
                paragraph.append(line)
            }
        }
        flushParagraph()
        return blocks
    }

    // MARK: Lines

    /// Capped, line endings unified, control characters dropped (tabs become spaces).
    private static func cleaned(_ text: String) -> String {
        let capped = String(text.prefix(LayoutAssistantLimits.maxCritiqueLength))
        var scalars = String.UnicodeScalarView()
        var previousWasCarriageReturn = false
        for scalar in capped.unicodeScalars {
            defer { previousWasCarriageReturn = scalar == "\r" }
            if scalar == "\n" {
                if !previousWasCarriageReturn { scalars.append("\n") }
            } else if scalar == "\r" {
                scalars.append("\n")
            } else if scalar == "\t" {
                scalars.append(" ")
            } else if !CharacterSet.controlCharacters.contains(scalar) {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    private static func heading(in line: String) -> (Int, String)? {
        for level in stride(from: 3, through: 1, by: -1) {
            let prefix = String(repeating: "#", count: level) + " "
            guard line.hasPrefix(prefix) else { continue }
            let content = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return content.isEmpty ? nil : (level, content)
        }
        return nil
    }

    private static func bullet(in line: String) -> String? {
        for marker in bulletMarkers where line.hasPrefix(marker) {
            let content = String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            return content.isEmpty ? nil : content
        }
        return nil
    }

    private static func numbered(in line: String) -> (Int, String)? {
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count <= maxNumberDigits, let number = Int(digits) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") else { return nil }
        let content = String(rest.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        return content.isEmpty ? nil : (number, content)
    }

    // MARK: Spans

    /// `**bold**` pairs become bold spans; an unmatched marker stays literal text.
    static func spans(from content: String) -> [AssistantTextSpan] {
        var parts = content.components(separatedBy: boldMarker)
        if parts.count % 2 == 0, let last = parts.popLast() {
            // An odd number of markers: the last one has no partner.
            let joined = (parts.popLast() ?? "") + boldMarker + last
            parts.append(joined)
        }
        var spans: [AssistantTextSpan] = []
        for (index, part) in parts.enumerated() where !part.isEmpty {
            let isBold = index % 2 == 1
            if let last = spans.last, last.isBold == isBold {
                spans[spans.count - 1].text += part
            } else {
                spans.append(AssistantTextSpan(text: part, isBold: isBold))
            }
        }
        return spans
    }
}
