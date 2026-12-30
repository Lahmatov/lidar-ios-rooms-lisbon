import SwiftUI
import ScanSpaceKit

/// The "Shopping List" page: one row per product, rounded up to whole packs.
struct FinishEstimateShoppingView: View {
    let rows: [FinishEstimateRow]

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            if rows.isEmpty {
                RoomListFootnote(text: "There are no materials to buy.")
            } else {
                RoomListFootnote(text: FinishEstimateText.aggregationNote)
            }
            ForEach(rows) { row in
                RetroDivider()
                FinishEstimateRowView(row: row)
            }
        }
    }
}

/// What holds for both pages: furniture, totals per currency and the assumptions.
struct FinishEstimateSummaryView: View {
    let content: FinishEstimateContent

    var body: some View {
        if !content.furniture.isEmpty {
            RetroGroupBox("Furniture") {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    ForEach(content.furniture) { row in
                        FinishEstimateRowView(row: row)
                    }
                }
            }
        }
        if !content.totals.isEmpty {
            RetroGroupBox("Totals") {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    ForEach(content.totals) { total in
                        FinishEstimateTotalView(total: total)
                    }
                }
            }
        }
        if !content.assumptions.isEmpty {
            RetroGroupBox("Assumptions") {
                VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                    ForEach(content.assumptions, id: \.self) { assumption in
                        RoomListFootnote(text: assumption)
                    }
                }
            }
        }
        RetroHint(FinishEstimateText.approximateNote)
    }
}
