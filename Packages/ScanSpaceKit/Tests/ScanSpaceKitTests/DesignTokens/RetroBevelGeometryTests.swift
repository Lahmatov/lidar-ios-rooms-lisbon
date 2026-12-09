import Testing
@testable import ScanSpaceKit

@Suite("RetroBevelGeometry")
struct RetroBevelGeometryTests {
    /// Rings per style and the (top-left, bottom-right) tones of each, outside in.
    private static let expectedRings: [RetroBevelStyle: [(RetroTone, RetroTone)]] = [
        .raised: [(.highlight, .darkShadow), (.light, .shadow)],
        .window: [(.light, .darkShadow), (.highlight, .shadow)],
        .sunken: [(.shadow, .highlight), (.darkShadow, .light)],
        .pressed: [(.darkShadow, .highlight), (.shadow, .light)],
        .thinRaised: [(.highlight, .shadow)],
        .thinSunken: [(.shadow, .highlight)],
        .etched: [(.highlight, .highlight), (.shadow, .shadow)],
        .defaultRaised: [(.darkShadow, .darkShadow), (.highlight, .darkShadow), (.light, .shadow)],
        .flat: [],
    ]

    private static let lineWidths: [Double] = [1, 0.5, 0.25]

    private func overlaps(_ first: RetroRect, _ second: RetroRect) -> Bool {
        first.x < second.maxX && second.x < first.maxX && first.y < second.maxY && second.y < first.maxY
    }

    private func box(for lineWidth: Double) -> (width: Double, height: Double) {
        (40 * lineWidth * 4, 24 * lineWidth * 4)
    }

    @Test func tableCoversEveryStyle() {
        #expect(Set(Self.expectedRings.keys) == Set(RetroBevelStyle.allCases))
    }

    @Test(arguments: RetroBevelStyle.allCases)
    func stripCountMatchesTheRings(style: RetroBevelStyle) throws {
        let rings = try #require(Self.expectedRings[style])
        let edges = RetroBevelGeometry.edges(width: 40, height: 24, lineWidth: 1, style: style)
        #expect(edges.count == rings.count * 4)
        #expect(rings.count == style.lineCount || style == .defaultRaised || style == .etched)
    }

    @Test(arguments: RetroBevelStyle.allCases)
    func everyStripIsInsideTheBox(style: RetroBevelStyle) {
        for lineWidth in Self.lineWidths {
            let size = box(for: lineWidth)
            let edges = RetroBevelGeometry.edges(
                width: size.width, height: size.height, lineWidth: lineWidth, style: style
            )
            for edge in edges {
                let rect = edge.rect
                #expect(rect.x >= 0 && rect.y >= 0, "\(style) strip starts outside")
                #expect(rect.maxX <= size.width && rect.maxY <= size.height, "\(style) strip ends outside")
                #expect(rect.width > 0 && rect.height > 0, "\(style) has an empty strip")
            }
        }
    }

    @Test(arguments: RetroBevelStyle.allCases)
    func stripsOfOneRingDoNotOverlap(style: RetroBevelStyle) {
        let edges = RetroBevelGeometry.edges(width: 40, height: 24, lineWidth: 1, style: style)
        for ringStart in stride(from: 0, to: edges.count, by: 4) {
            let ring = Array(edges[ringStart..<ringStart + 4])
            for first in 0..<ring.count {
                for second in (first + 1)..<ring.count {
                    #expect(!overlaps(ring[first].rect, ring[second].rect), "\(style) ring \(ringStart / 4)")
                }
            }
        }
    }

    @Test(arguments: RetroBevelStyle.allCases)
    func tonesFollowTheStyle(style: RetroBevelStyle) throws {
        let rings = try #require(Self.expectedRings[style])
        let edges = RetroBevelGeometry.edges(width: 40, height: 24, lineWidth: 1, style: style)
        for (index, pair) in rings.enumerated() {
            let ring = Array(edges[index * 4..<index * 4 + 4])
            // Strips are top, left (top-left tone), bottom, right (bottom-right tone).
            #expect(ring[0].tone == pair.0 && ring[1].tone == pair.0, "\(style) ring \(index) top-left")
            #expect(ring[2].tone == pair.1 && ring[3].tone == pair.1, "\(style) ring \(index) bottom-right")
        }
    }

    @Test(arguments: RetroBevelStyle.allCases)
    func coordinatesAreMultiplesOfTheLineWidth(style: RetroBevelStyle) {
        for lineWidth in Self.lineWidths {
            let size = box(for: lineWidth)
            let edges = RetroBevelGeometry.edges(
                width: size.width, height: size.height, lineWidth: lineWidth, style: style
            )
            for edge in edges {
                for value in [edge.rect.x, edge.rect.y, edge.rect.width, edge.rect.height] {
                    let steps = value / lineWidth
                    #expect(steps == steps.rounded(), "\(style): \(value) is not a multiple of \(lineWidth)")
                }
            }
        }
    }

    @Test func raisedAndSunkenAreLitFromOppositeSides() {
        let raised = RetroBevelGeometry.edges(width: 20, height: 20, lineWidth: 1, style: .raised)
        let sunken = RetroBevelGeometry.edges(width: 20, height: 20, lineWidth: 1, style: .sunken)
        #expect(raised.first?.tone == .highlight)
        #expect(sunken.first?.tone == .shadow)
        #expect(raised[2].tone == .darkShadow)
        #expect(sunken[2].tone == .highlight)
    }

    @Test func borderWidthIsLinesTimesLineWidth() {
        #expect(RetroBevelGeometry.borderWidth(for: .raised, lineWidth: 1) == 2)
        #expect(RetroBevelGeometry.borderWidth(for: .thinSunken, lineWidth: 0.5) == 0.5)
        #expect(RetroBevelGeometry.borderWidth(for: .defaultRaised, lineWidth: 2) == 6)
        #expect(RetroBevelGeometry.borderWidth(for: .flat, lineWidth: 1) == 0)
        #expect(RetroBevelGeometry.borderWidth(for: .raised, lineWidth: -1) == 0)
        for style in RetroBevelStyle.allCases {
            #expect(RetroBevelGeometry.borderWidth(for: style, lineWidth: 1) == Double(style.lineCount))
        }
    }

    @Test func contentRectIsInsideTheBorder() {
        let raised = RetroBevelGeometry.contentRect(width: 40, height: 24, lineWidth: 1, style: .raised)
        #expect(raised == RetroRect(x: 2, y: 2, width: 36, height: 20))
        let flat = RetroBevelGeometry.contentRect(width: 40, height: 24, lineWidth: 1, style: .flat)
        #expect(flat == RetroRect(x: 0, y: 0, width: 40, height: 24))
        let tooSmall = RetroBevelGeometry.contentRect(width: 3, height: 3, lineWidth: 1, style: .raised)
        #expect(tooSmall.isEmpty)
        #expect(tooSmall.width == 0 && tooSmall.height == 0)
    }

    @Test func smallestUsableBoxStillDrawsEveryStyle() {
        for style in RetroBevelStyle.allCases where style != .flat {
            let side = 2 * RetroBevelGeometry.borderWidth(for: style, lineWidth: 1)
            let edges = RetroBevelGeometry.edges(width: side, height: side, lineWidth: 1, style: style)
            #expect(!edges.isEmpty, "\(style) at \(side) pt")
        }
    }

    @Test func tooSmallOrInvalidInputGivesNoStrips() {
        let styles = RetroBevelStyle.allCases
        for style in styles {
            #expect(RetroBevelGeometry.edges(width: 1, height: 100, lineWidth: 1, style: style).isEmpty)
            #expect(RetroBevelGeometry.edges(width: 100, height: 1, lineWidth: 1, style: style).isEmpty)
            #expect(RetroBevelGeometry.edges(width: .nan, height: 10, lineWidth: 1, style: style).isEmpty)
            #expect(RetroBevelGeometry.edges(width: 10, height: .infinity, lineWidth: 1, style: style).isEmpty)
            #expect(RetroBevelGeometry.edges(width: 10, height: 10, lineWidth: 0, style: style).isEmpty)
            #expect(RetroBevelGeometry.edges(width: 10, height: 10, lineWidth: -1, style: style).isEmpty)
            #expect(RetroBevelGeometry.edges(width: 10, height: 10, lineWidth: .nan, style: style).isEmpty)
            #expect(RetroBevelGeometry.edges(width: -10, height: 10, lineWidth: 1, style: style).isEmpty)
        }
    }

    @Test func flatHasNoStrips() {
        #expect(RetroBevelGeometry.edges(width: 40, height: 24, lineWidth: 1, style: .flat).isEmpty)
    }

    @Test func rectHelpers() {
        let rect = RetroRect(x: 1, y: 2, width: 3, height: 4)
        #expect(rect.maxX == 4)
        #expect(rect.maxY == 6)
        #expect(!rect.isEmpty)
        #expect(RetroRect(x: 0, y: 0, width: 0, height: 4).isEmpty)
    }
}
