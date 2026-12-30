import Foundation

// The estimate as pages of placed text: a plain value the app draws without making any
// layout decision. `EstimatePDFContent` makes the blocks, `EstimatePDFLayout` the pages.
// All positions are PDF points (1/72 inch), y down from the top left corner of the page.

/// The text styles of the PDF. Paper does not follow Dynamic Type, so sizes are fixed.
/// Every style is monospaced: the width of a text is then known without a font.
public enum EstimatePDFTextStyle: String, CaseIterable, Sendable {
    case title
    case heading
    case subheading
    case body
    case bodyBold
    case table
    case tableBold
    /// Dimensions and room labels in the plan.
    case planLabel

    public var fontSize: Double {
        switch self {
        case .title: 16
        case .heading: 12
        case .subheading: 10
        case .body, .bodyBold: 9
        case .table, .tableBold: 8
        case .planLabel: 7
        }
    }

    public var lineHeight: Double {
        switch self {
        case .title: 21
        case .heading: 16
        case .subheading: 13
        case .body, .bodyBold: 12
        case .table, .tableBold: 11
        case .planLabel: 9
        }
    }

    public var isBold: Bool {
        switch self {
        case .title, .heading, .subheading, .bodyBold, .tableBold: true
        case .body, .table, .planLabel: false
        }
    }

    /// Width of one character relative to the font size. The system monospaced font needs
    /// about 0.62, so lines end a little before the edge instead of running over it.
    public static let characterWidthFactor: Double = 0.64

    public var characterWidth: Double { fontSize * Self.characterWidthFactor }

    /// How many characters fit into `width` points; at least 1.
    public func maxCharacters(inWidth width: Double) -> Int {
        guard width.isFinite, width > 0 else { return 1 }
        return Swift.max(1, Int((width / characterWidth).rounded(.down)))
    }
}

/// Text measured in monospaced character cells.
enum EstimatePDFText {
    static let ellipsis = "..."
    /// Scalars from here on (after Latin, Greek and Cyrillic) count as two cells: they may
    /// come from a wider fallback font (CJK, emoji).
    private static let firstWideScalar: UInt32 = 0x0530

    static func width(_ character: Character) -> Int {
        guard let first = character.unicodeScalars.first else { return 0 }
        return first.value < firstWideScalar ? 1 : 2
    }

    static func width(_ text: String) -> Int {
        text.reduce(0) { $0 + width($1) }
    }

    /// `text` in lines of at most `maxWidth` cells. Breaks at spaces and line breaks; a
    /// word longer than a line is cut. Never empty.
    static func wrap(_ text: String, maxWidth: Int) -> [String] {
        // Two cells is the widest character.
        let limit = Swift.max(2, maxWidth)
        let paragraphs = text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
        return paragraphs.flatMap { wrapParagraph($0, limit: limit) }
    }

    private static func wrapParagraph(_ paragraph: Substring, limit: Int) -> [String] {
        var lines: [String] = []
        var line = ""
        var lineWidth = 0
        // Non-breaking spaces ("12,50 €") are no break opportunity on purpose.
        for word in paragraph.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            let wordWidth = width(String(word))
            if !line.isEmpty, lineWidth + 1 + wordWidth <= limit {
                line.append(" ")
                line.append(contentsOf: word)
                lineWidth += 1 + wordWidth
                continue
            }
            if !line.isEmpty {
                lines.append(line)
                line = ""
                lineWidth = 0
            }
            for character in word {
                let characterWidth = width(character)
                if lineWidth + characterWidth > limit {
                    lines.append(line)
                    line = ""
                    lineWidth = 0
                }
                line.append(character)
                lineWidth += characterWidth
            }
        }
        if !line.isEmpty || lines.isEmpty { lines.append(line) }
        return lines
    }

    /// `text` on one line of at most `maxWidth` cells, ending in "..." when it was cut.
    static func truncate(_ text: String, maxWidth: Int) -> String {
        let singleLine = text.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        return width(singleLine) > maxWidth ? cut(singleLine, maxWidth: maxWidth) : singleLine
    }

    /// As much of `text` as fits in front of "...".
    private static func cut(_ text: String, maxWidth: Int) -> String {
        let available = Swift.max(0, maxWidth - ellipsis.count)
        var result = ""
        var used = 0
        for character in text {
            let characterWidth = width(character)
            guard used + characterWidth <= available else { break }
            result.append(character)
            used += characterWidth
        }
        return result + ellipsis
    }

    /// The first `count` lines; the last one ends in "..." when lines were dropped.
    static func cap(_ lines: [String], count: Int, maxWidth: Int) -> [String] {
        guard count > 0, lines.count > count else { return lines }
        return Array(lines.prefix(count - 1)) + [cut(lines[count - 1], maxWidth: maxWidth)]
    }
}

// MARK: - Blocks

/// A column of a table.
public struct EstimatePDFColumn: Equatable, Sendable {
    public var title: String
    /// Share of the content width; the fractions of a table add up to 1.
    public var fraction: Double
    /// Numbers are set flush right.
    public var isTrailing: Bool

    public init(_ title: String, fraction: Double, isTrailing: Bool = false) {
        self.title = title
        self.fraction = fraction
        self.isTrailing = isTrailing
    }
}

/// A piece of the document, before it has a place on a page.
public enum EstimatePDFBlock: Equatable, Sendable {
    case title(String)
    case heading(String)
    case subheading(String)
    case keyValue(label: String, value: String, isEmphasized: Bool)
    /// Repeated by the layout when its rows continue on another page.
    case tableHeader([EstimatePDFColumn])
    /// One cell per column, in the same order.
    case tableRow(columns: [EstimatePDFColumn], cells: [String])
    case paragraph(String)
    /// Takes a page of its own, in the orientation of the sheet.
    case planSheet(PlanSheetLayout)
}

// MARK: - Pages

/// One line of text at its place.
public struct EstimatePDFTextRun: Equatable, Sendable {
    public var text: String
    /// Left edge of the text's box.
    public var x: Double
    /// Top edge of the line.
    public var y: Double
    /// Width of the text's box; a trailing text ends at `x + width`.
    public var width: Double
    public var style: EstimatePDFTextStyle
    public var isTrailing: Bool

    public init(
        text: String, x: Double, y: Double, width: Double,
        style: EstimatePDFTextStyle, isTrailing: Bool = false
    ) {
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.style = style
        self.isTrailing = isTrailing
    }
}

/// A block on its page.
public struct EstimatePDFPlacedBlock: Equatable, Sendable {
    public var block: EstimatePDFBlock
    public var y: Double
    public var height: Double
    public var runs: [EstimatePDFTextRun]
    /// Where a line across the content is drawn (under table headers and rows).
    public var ruleY: Double?

    public init(block: EstimatePDFBlock, y: Double, height: Double, runs: [EstimatePDFTextRun], ruleY: Double? = nil) {
        self.block = block
        self.y = y
        self.height = height
        self.runs = runs
        self.ruleY = ruleY
    }
}

public struct EstimatePDFPage: Equatable, Sendable {
    public var width: Double
    public var height: Double
    public var blocks: [EstimatePDFPlacedBlock]
    /// "Page 2 of 5"; also one of the `footer` runs.
    public var label: String
    public var footer: [EstimatePDFTextRun]

    public init(
        width: Double, height: Double, blocks: [EstimatePDFPlacedBlock],
        label: String, footer: [EstimatePDFTextRun]
    ) {
        self.width = width
        self.height = height
        self.blocks = blocks
        self.label = label
        self.footer = footer
    }
}

/// The finished document. Always has at least one page.
public struct EstimatePDFDocument: Equatable, Sendable {
    /// A4 in portrait, in points.
    public static let a4Width: Double = 595
    public static let a4Height: Double = 842

    /// For the file's metadata.
    public var title: String
    public var pages: [EstimatePDFPage]

    public init(title: String, pages: [EstimatePDFPage]) {
        self.title = title
        self.pages = pages
    }
}
