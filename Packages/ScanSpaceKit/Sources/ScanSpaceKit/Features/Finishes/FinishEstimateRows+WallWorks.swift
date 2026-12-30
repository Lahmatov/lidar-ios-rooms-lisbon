import Foundation

extension FinishEstimateRows {
    /// The "Demolished" and "Built" rows of the wall works; none when there are no wall
    /// works. Lengths follow the length unit of the settings, areas are square metres.
    func wallWorksRows(_ works: WallWorksSummary) -> [FinishEstimateRow] {
        guard !works.isEmpty else { return [] }
        return [
            wallWorksRow(
                id: "wallworks-demolished", title: PlanEditText.demolishedLabel,
                count: works.demolishedWallCount, length: works.demolishedLengthMeters,
                area: works.demolishedAreaSquareMeters
            ),
            wallWorksRow(
                id: "wallworks-built", title: "Built",
                count: works.builtWallCount, length: works.builtLengthMeters,
                area: works.builtAreaSquareMeters
            ),
        ]
    }

    private func wallWorksRow(
        id: String, title: String, count: Int, length: Double, area: Double
    ) -> FinishEstimateRow {
        let lengthText = lengthUnit.format(meters: length, locale: locale)
        let walls = count == 1 ? "1 wall" : "\(count) walls"
        return FinishEstimateRow(
            id: id,
            title: title,
            subtitle: walls,
            values: [
                FinishEstimateValue("Length", lengthText),
                FinishEstimateValue("Wall area", quantity(area, .squareMeter)),
            ],
            issueText: nil,
            notes: [],
            spokenText: sentences([
                "\(title): \(walls)", "Length \(lengthText)", "Wall area \(spokenQuantity(area, .squareMeter))",
            ])
        )
    }
}
