import SwiftUI
import ScanSpaceKit

/// The walls an edited plan demolishes and builds, as quantities without prices, with
/// what the figures mean and the safety note.
struct FinishEstimateWallWorksView: View {
    let rows: [FinishEstimateRow]

    var body: some View {
        RetroGroupBox("Wall works") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                ForEach(rows) { row in
                    FinishEstimateRowView(row: row)
                    RetroDivider()
                }
                FinishEstimateNoteRow(text: WallWorksSummary.areaNote)
                FinishEstimateNoteRow(text: PlanEditText.correctionNote)
                FinishEstimateNoteRow(text: PlanEditText.safetyNote)
            }
        }
    }
}

/// A sentence as a plain row that VoiceOver reads in one go.
private struct FinishEstimateNoteRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.retroBody)
            .foregroundStyle(RetroColor.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: RetroMetrics.minimumHitTarget, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }
}
