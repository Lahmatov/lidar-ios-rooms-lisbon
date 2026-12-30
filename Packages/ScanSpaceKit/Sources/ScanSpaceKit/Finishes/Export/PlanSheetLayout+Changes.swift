import Foundation

// The marks of demolished and new walls on the plan sheet of an edited plan. They differ
// without colour: a demolished wall is a dashed outline with a diagonal cross, a new
// wall is hatched. Everything is placed here, so the app only draws it.
extension PlanSheetLayout {
    public struct Segment: Equatable, Sendable {
        public var start: CGPoint
        public var end: CGPoint
    }

    /// One marked wall (or legend sample) in paper points.
    public struct WallMark: Identifiable, Equatable, Sendable {
        /// The wall's id.
        public var id: UUID
        /// The outline, four corners.
        public var corners: [CGPoint]
        /// The cross of a demolished wall, the hatching of a new one.
        public var strokes: [Segment]
    }

    /// Above the title block: a sample of each mark with its word, then the safety note.
    public struct Legend: Equatable, Sendable {
        public var demolishedSample: WallMark
        public var newSample: WallMark
        /// Part of the page's footer texts.
        public var runs: [EstimatePDFTextRun]
    }

    public struct Changes: Equatable, Sendable {
        public var demolished: [WallMark]
        public var added: [WallMark]
        public var legend: Legend
    }
}

extension PlanSheetLayout.Changes {
    /// Thinner walls are widened on paper to this, so their marks can be seen.
    static let minimumMarkThickness: Double = 5
    static let hatchSpacing: Double = 3
    static let sampleWidth: Double = 28
    static let sampleHeight: Double = 8
    private static let sampleGap: Double = 6
    private static let entryWidth: Double = 110
    /// Between the legend and the title block.
    private static let bottomGap: Double = 4

    private static let noteStyle = EstimatePDFTextStyle.table

    /// The note's lines on the narrower page, so the height holds for both orientations.
    private static func noteLines(width: Double) -> [String] {
        EstimatePDFText.wrap(PlanEditText.safetyNote, maxWidth: noteStyle.maxCharacters(inWidth: width))
    }

    /// Space the legend takes above the title block.
    static var legendHeight: Double {
        let width: Double = EstimatePDFDocument.a4Width - 2 * PlanSheetLayout.sheetMargin
        let lineCount = 1 + noteLines(width: width).count
        return Double(lineCount) * noteStyle.lineHeight + bottomGap
    }

    /// `nil` when no wall is demolished or new.
    static func make(
        changes: PlanChangeSet,
        context: PlanLayout.Context,
        titleBlock: CGRect
    ) -> PlanSheetLayout.Changes? {
        guard !changes.hasNoWallWorks else { return nil }
        let demolished = changes.demolishedWalls.compactMap { wall in
            corners(of: wall, context: context).map { crossed(id: wall.id, corners: $0) }
        }
        let added = changes.newWalls.compactMap { wall in
            corners(of: wall, context: context).map { hatched(id: wall.id, corners: $0) }
        }
        return PlanSheetLayout.Changes(demolished: demolished, added: added, legend: legend(above: titleBlock))
    }

    private static func corners(of wall: FloorPlan.Wall, context: PlanLayout.Context) -> [CGPoint]? {
        var drawn = wall
        let minimum: Double = minimumMarkThickness / context.transform.scale
        drawn.thickness = Swift.max(PlanLayout.usableThickness(wall.thickness), minimum)
        return context.wallShape(drawn)?.corners
    }

    private static func crossed(id: UUID, corners: [CGPoint]) -> PlanSheetLayout.WallMark {
        let strokes = corners.count == 4
            ? [
                PlanSheetLayout.Segment(start: corners[0], end: corners[2]),
                PlanSheetLayout.Segment(start: corners[1], end: corners[3]),
            ]
            : []
        return PlanSheetLayout.WallMark(id: id, corners: corners, strokes: strokes)
    }

    private static func hatched(id: UUID, corners: [CGPoint]) -> PlanSheetLayout.WallMark {
        PlanSheetLayout.WallMark(id: id, corners: corners, strokes: hatching(corners))
    }

    /// Parallel lines at 45 degrees to the wall (its first edge), clipped to the outline,
    /// so they never run along it.
    static func hatching(_ corners: [CGPoint]) -> [PlanSheetLayout.Segment] {
        guard corners.count == 4 else { return [] }
        let dx = Double(corners[1].x) - Double(corners[0].x)
        let dy = Double(corners[1].y) - Double(corners[0].y)
        let angle = atan2(dy, dx) + Double.pi / 4
        // Every point of one line has the same projection onto the line's normal.
        let normalX = -sin(angle)
        let normalY = cos(angle)
        let offsets = corners.map { Double($0.x) * normalX + Double($0.y) * normalY }
        guard let low = offsets.min(), let high = offsets.max(), (high - low).isFinite else { return [] }
        return stride(from: low + hatchSpacing / 2, to: high, by: hatchSpacing).compactMap { offset in
            chord(of: corners, offsets: offsets, at: offset)
        }
    }

    /// Where the line at `offset` crosses the convex outline.
    private static func chord(of corners: [CGPoint], offsets: [Double], at offset: Double) -> PlanSheetLayout.Segment? {
        var crossings: [CGPoint] = []
        for index in corners.indices {
            let next = (index + 1) % corners.count
            let first = offsets[index]
            let second = offsets[next]
            // Half open, so a line through a corner counts it once.
            guard (first <= offset) != (second <= offset) else { continue }
            let fraction = (offset - first) / (second - first)
            let x = Double(corners[index].x) + (Double(corners[next].x) - Double(corners[index].x)) * fraction
            let y = Double(corners[index].y) + (Double(corners[next].y) - Double(corners[index].y)) * fraction
            crossings.append(CGPoint(x: x, y: y))
        }
        guard crossings.count == 2 else { return nil }
        return PlanSheetLayout.Segment(start: crossings[0], end: crossings[1])
    }

    private static func legend(above titleBlock: CGRect) -> PlanSheetLayout.Legend {
        let left = Double(titleBlock.origin.x)
        let width = Double(titleBlock.size.width)
        let top: Double = Double(titleBlock.origin.y) - legendHeight
        let lineHeight = noteStyle.lineHeight
        let sampleTop: Double = top + (lineHeight - sampleHeight) / 2
        let newLeft: Double = left + entryWidth
        let labelOffset: Double = sampleWidth + sampleGap
        let labelWidth: Double = entryWidth - labelOffset - sampleGap
        var runs = [
            EstimatePDFTextRun(
                text: PlanEditText.demolishedLabel, x: left + labelOffset, y: top, width: labelWidth, style: noteStyle
            ),
            EstimatePDFTextRun(
                text: PlanEditText.newLabel, x: newLeft + labelOffset, y: top, width: labelWidth, style: noteStyle
            ),
        ]
        for (index, line) in noteLines(width: width).enumerated() {
            let y: Double = top + Double(index + 1) * lineHeight
            runs.append(EstimatePDFTextRun(text: line, x: left, y: y, width: width, style: noteStyle))
        }
        let sampleID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        return PlanSheetLayout.Legend(
            demolishedSample: crossed(id: sampleID, corners: sample(x: left, y: sampleTop)),
            newSample: hatched(id: sampleID, corners: sample(x: newLeft, y: sampleTop)),
            runs: runs
        )
    }

    private static func sample(x: Double, y: Double) -> [CGPoint] {
        [
            CGPoint(x: x, y: y), CGPoint(x: x + sampleWidth, y: y),
            CGPoint(x: x + sampleWidth, y: y + sampleHeight), CGPoint(x: x, y: y + sampleHeight),
        ]
    }
}
