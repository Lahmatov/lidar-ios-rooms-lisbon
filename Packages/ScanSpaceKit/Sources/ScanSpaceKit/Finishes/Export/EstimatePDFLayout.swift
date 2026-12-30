import Foundation

/// Puts the blocks of the estimate on A4 pages.
///
/// Rules: a heading or a table header is never the last block of a page; a table that
/// continues on another page repeats its header; long texts wrap by a conservative
/// characters-per-line estimate; a plan sheet has a page of its own; every page carries
/// "Page n of m".
public enum EstimatePDFLayout {
    // MARK: Constants (points)

    public static let margin: Double = 40
    public static let contentWidth: Double = EstimatePDFDocument.a4Width - 2 * margin
    /// Top edge of the footer line; the content ends above it.
    public static let footerY: Double = EstimatePDFDocument.a4Height - 34
    /// Height available for blocks on a page.
    public static let contentHeight: Double = footerY - 10 - margin

    /// Free space at the right of a table cell, so neighbouring columns never touch.
    static let cellGap: Double = 6
    /// Share of the content width a key-value line's label takes.
    static let labelFraction: Double = 0.6
    /// Longer texts are cut with "...", so one block can never fill a page. Texts that
    /// long are not produced by the app's own limits.
    static let maxTitleLines = 3
    static let maxRowLines = 12
    /// Longer paragraphs are split into several blocks, so they can continue on the next page.
    static let maxParagraphLines = 30
    /// Rounding differences below this do not start a new page.
    private static let tolerance: Double = 0.001

    // MARK: Document

    /// - Parameter contentHeight: height for blocks on a page; smaller in tests.
    public static func makeDocument(
        title: String,
        blocks: [EstimatePDFBlock],
        contentHeight: Double = EstimatePDFLayout.contentHeight
    ) -> EstimatePDFDocument {
        let drafts = paginate(prepared(blocks), contentHeight: contentHeight)
        let pages = drafts.enumerated().map { index, draft in
            page(draft, label: "Page \(index + 1) of \(drafts.count)", title: title)
        }
        return EstimatePDFDocument(title: title, pages: pages)
    }

    /// Height of `block` on a page; 0 for a plan sheet, which is not placed among text.
    static func height(of block: EstimatePDFBlock) -> Double {
        place(block, atY: 0).height
    }

    // MARK: Preparing

    /// Splits long paragraphs and drops headings and table headers nothing follows.
    private static func prepared(_ blocks: [EstimatePDFBlock]) -> [EstimatePDFBlock] {
        var reversed: [EstimatePDFBlock] = []
        for block in blocks.flatMap(splittingLongParagraph).reversed() {
            if isNeeded(block, before: reversed.last) { reversed.append(block) }
        }
        return Array(reversed.reversed())
    }

    private static func isNeeded(_ block: EstimatePDFBlock, before next: EstimatePDFBlock?) -> Bool {
        switch block {
        case .heading, .subheading:
            if case .planSheet? = next { return false }
            return next != nil
        case .tableHeader:
            if case .tableRow? = next { return true }
            return false
        case .title, .keyValue, .tableRow, .paragraph, .planSheet:
            return true
        }
    }

    private static func splittingLongParagraph(_ block: EstimatePDFBlock) -> [EstimatePDFBlock] {
        guard case .paragraph(let text) = block else { return [block] }
        let style = EstimatePDFTextStyle.body
        let lines = EstimatePDFText.wrap(text, maxWidth: style.maxCharacters(inWidth: contentWidth))
        guard lines.count > maxParagraphLines else { return [block] }
        return stride(from: 0, to: lines.count, by: maxParagraphLines).map { start in
            let end = Swift.min(start + maxParagraphLines, lines.count)
            return .paragraph(lines[start..<end].joined(separator: "\n"))
        }
    }

    // MARK: Pagination

    private struct PageDraft {
        var blocks: [EstimatePDFPlacedBlock] = []
        var sheet: PlanSheetLayout?
    }

    private struct Paginator {
        let contentHeight: Double
        var drafts: [PageDraft] = []
        var current: [EstimatePDFPlacedBlock] = []
        var usedHeight: Double = 0
        /// The table the last block belongs to.
        var tableColumns: [EstimatePDFColumn]?

        /// - Parameter keptHeight: height of `block` and of everything that must stay on
        ///   the same page with it.
        mutating func add(_ block: EstimatePDFBlock, keptHeight: Double) {
            if case .planSheet(let sheet) = block {
                finishPage()
                drafts.append(PageDraft(blocks: [EstimatePDFLayout.place(block, atY: 0)], sheet: sheet))
                tableColumns = nil
                return
            }
            if !current.isEmpty, usedHeight + keptHeight > contentHeight + EstimatePDFLayout.tolerance {
                finishPage()
                if case .tableRow = block, let tableColumns {
                    append(.tableHeader(tableColumns))
                }
            }
            append(block)
            switch block {
            case .tableHeader(let columns), .tableRow(let columns, _): tableColumns = columns
            case .title, .heading, .subheading, .keyValue, .paragraph, .planSheet: tableColumns = nil
            }
        }

        mutating func finishPage() {
            guard !current.isEmpty else { return }
            drafts.append(PageDraft(blocks: current))
            current = []
            usedHeight = 0
        }

        private mutating func append(_ block: EstimatePDFBlock) {
            let placed = EstimatePDFLayout.place(block, atY: EstimatePDFLayout.margin + usedHeight)
            current.append(placed)
            usedHeight += placed.height
        }
    }

    private static func paginate(_ blocks: [EstimatePDFBlock], contentHeight: Double) -> [PageDraft] {
        let kept = keptHeights(of: blocks)
        var paginator = Paginator(contentHeight: contentHeight)
        for (block, keptHeight) in zip(blocks, kept) {
            paginator.add(block, keptHeight: keptHeight)
        }
        paginator.finishPage()
        // A PDF file needs a page.
        return paginator.drafts.isEmpty ? [PageDraft()] : paginator.drafts
    }

    /// For every block its height plus, for headings and table headers, the height of
    /// what follows up to and including the first block that can end a page.
    private static func keptHeights(of blocks: [EstimatePDFBlock]) -> [Double] {
        var reversed: [Double] = []
        for block in blocks.reversed() {
            let following = keepsWithNext(block) ? (reversed.last ?? 0) : 0
            reversed.append(height(of: block) + following)
        }
        return Array(reversed.reversed())
    }

    private static func keepsWithNext(_ block: EstimatePDFBlock) -> Bool {
        switch block {
        case .title, .heading, .subheading, .tableHeader: true
        case .keyValue, .tableRow, .paragraph, .planSheet: false
        }
    }

    private static func page(_ draft: PageDraft, label: String, title: String) -> EstimatePDFPage {
        if let sheet = draft.sheet {
            return EstimatePDFPage(
                width: sheet.orientation.pageWidth, height: sheet.orientation.pageHeight,
                blocks: draft.blocks, label: label,
                footer: sheet.titleBlockRuns(pageLabel: label) + (sheet.changes?.legend.runs ?? [])
            )
        }
        let style = EstimatePDFTextStyle.table
        let labelWidth: Double = 100
        let titleWidth: Double = contentWidth - labelWidth
        let name = EstimatePDFText.truncate(title, maxWidth: style.maxCharacters(inWidth: titleWidth))
        let footer = [
            EstimatePDFTextRun(text: name, x: margin, y: footerY, width: titleWidth, style: style),
            EstimatePDFTextRun(
                text: label, x: margin + titleWidth, y: footerY, width: labelWidth, style: style, isTrailing: true
            ),
        ]
        return EstimatePDFPage(
            width: EstimatePDFDocument.a4Width, height: EstimatePDFDocument.a4Height,
            blocks: draft.blocks, label: label, footer: footer
        )
    }

    // MARK: Placing one block

    /// One column of text inside a block.
    private struct Strip {
        var text: String
        var x: Double
        var width: Double
        var isTrailing = false
    }

    static func place(_ block: EstimatePDFBlock, atY y: Double) -> EstimatePDFPlacedBlock {
        switch block {
        case .title(let text):
            return place(block, fullWidth(text), style: .title, y: y, top: 0, bottom: 6, maxLines: maxTitleLines)
        case .heading(let text):
            return place(block, fullWidth(text), style: .heading, y: y, top: 14, bottom: 4, maxLines: maxTitleLines)
        case .subheading(let text):
            return place(block, fullWidth(text), style: .subheading, y: y, top: 8, bottom: 3, maxLines: maxTitleLines)
        case .paragraph(let text):
            return place(block, fullWidth(text), style: .body, y: y, top: 0, bottom: 4, maxLines: maxParagraphLines)
        case .keyValue(let label, let value, let isEmphasized):
            let labelWidth: Double = contentWidth * labelFraction
            let strips = [
                Strip(text: label, x: margin, width: labelWidth - cellGap),
                Strip(text: value, x: margin + labelWidth, width: contentWidth - labelWidth, isTrailing: true),
            ]
            let style: EstimatePDFTextStyle = isEmphasized ? .bodyBold : .body
            return place(block, strips, style: style, y: y, top: 1, bottom: 2, maxLines: maxRowLines)
        case .tableHeader(let columns):
            let strips = cells(columns.map(\.title), in: columns)
            return place(block, strips, style: .tableBold, y: y, top: 2, bottom: 3, maxLines: maxTitleLines, hasRule: true)
        case .tableRow(let columns, let texts):
            let strips = cells(texts, in: columns)
            return place(block, strips, style: .table, y: y, top: 2, bottom: 2, maxLines: maxRowLines, hasRule: true)
        case .planSheet:
            return EstimatePDFPlacedBlock(block: block, y: 0, height: 0, runs: [])
        }
    }

    private static func fullWidth(_ text: String) -> [Strip] {
        [Strip(text: text, x: margin, width: contentWidth)]
    }

    private static func cells(_ texts: [String], in columns: [EstimatePDFColumn]) -> [Strip] {
        var x = margin
        var strips: [Strip] = []
        for (text, column) in zip(texts, columns) {
            let width: Double = contentWidth * column.fraction
            strips.append(Strip(text: text, x: x, width: width - cellGap, isTrailing: column.isTrailing))
            x += width
        }
        return strips
    }

    private static func place(
        _ block: EstimatePDFBlock,
        _ strips: [Strip],
        style: EstimatePDFTextStyle,
        y: Double,
        top: Double,
        bottom: Double,
        maxLines: Int,
        hasRule: Bool = false
    ) -> EstimatePDFPlacedBlock {
        var runs: [EstimatePDFTextRun] = []
        var lineCount = 1
        for strip in strips {
            let maxCharacters = style.maxCharacters(inWidth: strip.width)
            let wrapped = EstimatePDFText.wrap(strip.text, maxWidth: maxCharacters)
            let lines = EstimatePDFText.cap(wrapped, count: maxLines, maxWidth: maxCharacters)
            lineCount = Swift.max(lineCount, lines.count)
            for (index, line) in lines.enumerated() where !line.isEmpty {
                runs.append(EstimatePDFTextRun(
                    text: line, x: strip.x, y: y + top + Double(index) * style.lineHeight,
                    width: strip.width, style: style, isTrailing: strip.isTrailing
                ))
            }
        }
        let height: Double = top + Double(lineCount) * style.lineHeight + bottom
        return EstimatePDFPlacedBlock(
            block: block, y: y, height: height, runs: runs, ruleY: hasRule ? y + height : nil
        )
    }
}
