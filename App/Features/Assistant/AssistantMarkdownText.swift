import SwiftUI
import ScanSpaceKit

/// Model text as light markdown: headings, bullets, numbered items and bold. Built from
/// `AssistantMarkdown.blocks(from:)`; every run is shown as verbatim text, so links,
/// images and HTML in an answer can never become tappable (model text is untrusted).
struct AssistantMarkdownText: View {
    let text: String

    var body: some View {
        let blocks = AssistantMarkdown.blocks(from: text)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(blocks) { block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: AssistantTextBlock) -> some View {
        switch block.kind {
        case .heading(let level):
            Self.styledText(block.spans)
                .font(level <= 1 ? .headline : .subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
        case .bullet:
            marker("•", block)
        case .numbered(let number):
            marker("\(number).", block)
        case .paragraph:
            Self.styledText(block.spans)
        }
    }

    private func marker(_ marker: String, _ block: AssistantTextBlock) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: marker)
                .accessibilityHidden(true)
            Self.styledText(block.spans)
        }
        .accessibilityElement(children: .combine)
    }

    /// Concatenated `Text` runs, bold where the span says so. Never `Text(.init(markdown))`.
    static func styledText(_ spans: [AssistantTextSpan]) -> Text {
        spans.reduce(Text(verbatim: "")) { result, span in
            let run = Text(verbatim: span.text)
            return result + (span.isBold ? run.bold() : run)
        }
    }
}
