import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("AssistantMarkdown")
struct AssistantMarkdownTests {
    @Test("headings of level 1 to 3")
    func headings() {
        let blocks = AssistantMarkdown.blocks(from: "# One\n## Two\n### Three\n#### Four")

        #expect(blocks.map(\.kind) == [.heading(level: 1), .heading(level: 2), .heading(level: 3), .paragraph])
        #expect(blocks.map(\.plainText) == ["One", "Two", "Three", "#### Four"])
        #expect(blocks.map(\.id) == [0, 1, 2, 3])
    }

    @Test("bullets with dash, star and bullet character")
    func bullets() {
        let blocks = AssistantMarkdown.blocks(from: "- a\n* b\n• c")

        #expect(blocks.map(\.kind) == [.bullet, .bullet, .bullet])
        #expect(blocks.map(\.plainText) == ["a", "b", "c"])
    }

    @Test("numbered items keep their number")
    func numbered() {
        let blocks = AssistantMarkdown.blocks(from: "1. first\n2. second\n10. tenth\n3.no space")

        #expect(blocks.map(\.kind) == [.numbered(1), .numbered(2), .numbered(10), .paragraph])
        #expect(blocks.last?.plainText == "3.no space")
    }

    @Test("consecutive lines join into one paragraph and blank lines separate")
    func paragraphs() {
        let blocks = AssistantMarkdown.blocks(from: "line one\nline two\n\nnext")

        #expect(blocks.map(\.plainText) == ["line one line two", "next"])
        #expect(blocks.allSatisfy { $0.kind == .paragraph })
    }

    @Test("bold markers become bold spans")
    func bold() {
        let blocks = AssistantMarkdown.blocks(from: "Put the **sofa** by the **window** now")

        #expect(blocks.first?.spans == [
            AssistantTextSpan(text: "Put the ", isBold: false),
            AssistantTextSpan(text: "sofa", isBold: true),
            AssistantTextSpan(text: " by the ", isBold: false),
            AssistantTextSpan(text: "window", isBold: true),
            AssistantTextSpan(text: " now", isBold: false),
        ])
    }

    @Test("an unbalanced bold marker stays literal")
    func unbalancedBold() {
        let blocks = AssistantMarkdown.blocks(from: "a **b** c **d")

        #expect(blocks.first?.plainText == "a b c **d")
        #expect(blocks.first?.spans.filter(\.isBold).map(\.text) == ["b"])
        #expect(AssistantMarkdown.blocks(from: "**").first?.plainText == "**")
    }

    @Test("links, code, HTML and tables stay literal text")
    func literalText() {
        let text = "[click](https://evil.example)\n`code` <b>x</b> <script>alert(1)</script>\n| a | b |"

        let blocks = AssistantMarkdown.blocks(from: text)

        #expect(blocks.count == 1)
        #expect(blocks.first?.plainText.contains("[click](https://evil.example)") == true)
        #expect(blocks.first?.plainText.contains("<script>alert(1)</script>") == true)
        #expect(blocks.first?.plainText.contains("`code`") == true)
    }

    @Test("empty and whitespace input give no blocks")
    func emptyInput() {
        #expect(AssistantMarkdown.blocks(from: "").isEmpty)
        #expect(AssistantMarkdown.blocks(from: " \n\t\n  ").isEmpty)
        #expect(AssistantMarkdown.blocks(from: "- ").isEmpty == false)
    }

    @Test("control characters are dropped and CRLF is a line break")
    func controlCharacters() {
        let blocks = AssistantMarkdown.blocks(from: "a\u{0007}b\r\n- c\u{0000}d")

        #expect(blocks.map(\.plainText) == ["ab", "cd"])
        #expect(blocks.map(\.kind) == [.paragraph, .bullet])
    }

    @Test("input is capped at the critique length")
    func capsInput() {
        let long = String(repeating: "word ", count: 10_000)

        let blocks = AssistantMarkdown.blocks(from: long)

        let total = blocks.map(\.plainText.count).reduce(0, +)
        #expect(total <= LayoutAssistantLimits.maxCritiqueLength)
        #expect(total > 0)
    }
}
