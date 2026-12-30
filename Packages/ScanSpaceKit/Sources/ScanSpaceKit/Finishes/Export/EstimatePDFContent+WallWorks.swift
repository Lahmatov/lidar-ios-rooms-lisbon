import Foundation

extension EstimatePDFContentBuilder {
    private static let wallWorksColumns = [
        EstimatePDFColumn("Work", fraction: 0.40),
        EstimatePDFColumn("Walls", fraction: 0.14, isTrailing: true),
        EstimatePDFColumn("Length", fraction: 0.23, isTrailing: true),
        EstimatePDFColumn("Wall area", fraction: 0.23, isTrailing: true),
    ]

    /// Demolished and built walls, then what the figures mean; nothing without wall works.
    func wallWorks() -> [EstimatePDFBlock] {
        let works = input.wallWorks
        guard !works.isEmpty else { return [] }
        let rows = [
            [
                PlanEditText.demolishedLabel,
                "\(works.demolishedWallCount)",
                length(works.demolishedLengthMeters),
                area(works.demolishedAreaSquareMeters),
            ],
            [
                "Built",
                "\(works.builtWallCount)",
                length(works.builtLengthMeters),
                area(works.builtAreaSquareMeters),
            ],
        ]
        let notes = [WallWorksSummary.areaNote, PlanEditText.correctionNote, PlanEditText.safetyNote]
        let content = table(Self.wallWorksColumns, rows: rows) + notes.map { EstimatePDFBlock.paragraph($0) }
        return section("Wall works", content)
    }
}
