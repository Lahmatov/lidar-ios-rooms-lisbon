import CoreGraphics
import Foundation
import ScanSpaceKit
import UIKit

/// Draws the laid-out estimate into a PDF file. Every position comes from
/// `EstimatePDFDocument`; this only puts ink there, black on white (paper has no theme).
///
/// Uses Core Graphics and attributed strings only, no views, so it runs on a background
/// queue.
// NOTE: `UIGraphicsPDFRenderer`, `UIFont` and `NSAttributedString.draw(at:)` are assumed to
// have no main-actor annotation and to be safe off the main thread (UIKit's graphics
// contexts are per thread). The rest of the app draws on the main actor, so this is the
// first place that depends on it; EstimatePDFRendererTests renders on a background queue.
struct EstimatePDFRenderer: EstimatePDFRendering {
    func renderPDF(_ document: EstimatePDFDocument, to url: URL) throws {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: document.title,
            kCGPDFContextCreator as String: "ScanSpace",
        ]
        let bounds = CGRect(x: 0, y: 0, width: EstimatePDFDocument.a4Width, height: EstimatePDFDocument.a4Height)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds, format: format)
        // In memory first (text and lines: well below a megabyte), so a full disk or a missing
        // folder is an ordinary error of `Data.write` and never leaves half a file.
        let data = renderer.pdfData { context in
            for page in document.pages {
                // The plan sheet may be in landscape: every page brings its own size.
                context.beginPage(withBounds: CGRect(x: 0, y: 0, width: page.width, height: page.height), pageInfo: [:])
                draw(page, in: context.cgContext)
            }
        }
        try data.write(to: url, options: .atomic)
    }

    private func draw(_ page: EstimatePDFPage, in context: CGContext) {
        for placed in page.blocks {
            if case .planSheet(let sheet) = placed.block {
                EstimatePDFPlanDrawing.draw(sheet, in: context)
            }
            if let ruleY = placed.ruleY {
                drawRule(atY: ruleY, isHeader: isTableHeader(placed.block), in: context)
            }
            for run in placed.runs { EstimatePDFTextDrawing.draw(run) }
        }
        for run in page.footer { EstimatePDFTextDrawing.draw(run) }
    }

    private func isTableHeader(_ block: EstimatePDFBlock) -> Bool {
        if case .tableHeader = block { return true }
        return false
    }

    /// A line across the content: solid black under a table header, a grey hairline
    /// under a row.
    private func drawRule(atY y: Double, isHeader: Bool, in context: CGContext) {
        context.saveGState()
        context.setStrokeColor(gray: isHeader ? 0 : 0.7, alpha: 1)
        context.setLineWidth(isHeader ? 0.75 : 0.25)
        context.move(to: CGPoint(x: EstimatePDFLayout.margin, y: y))
        context.addLine(to: CGPoint(x: EstimatePDFLayout.margin + EstimatePDFLayout.contentWidth, y: y))
        context.strokePath()
        context.restoreGState()
    }
}

/// Text of the PDF, drawn into the current UIKit graphics context.
enum EstimatePDFTextDrawing {
    static func font(for style: EstimatePDFTextStyle) -> UIFont {
        UIFont.monospacedSystemFont(ofSize: style.fontSize, weight: style.isBold ? .bold : .regular)
    }

    static func attributedText(_ text: String, style: EstimatePDFTextStyle) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: font(for: style),
            .foregroundColor: UIColor.black,
        ])
    }

    static func draw(_ run: EstimatePDFTextRun) {
        let text = attributedText(run.text, style: run.style)
        let x = run.isTrailing ? run.x + run.width - Double(text.size().width) : run.x
        text.draw(at: CGPoint(x: x, y: run.y))
    }
}
