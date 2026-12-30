import SwiftUI
import ScanSpaceKit

// The rows of the estimate. Each is one VoiceOver element that reads a full sentence
// prepared by `FinishEstimateRows`; values stack under their titles at large text sizes.

struct FinishEstimateValueLine: View {
    let value: FinishEstimateValue

    var body: some View {
        RoomValueLine(title: value.title, value: value.value)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(value.title)
            .accessibilityValue(value.value)
    }
}

struct FinishEstimateRowView: View {
    let row: FinishEstimateRow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.title)
                .font(.retroCaption)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle = row.subtitle {
                Text(subtitle)
                    .font(.retroSmall)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(row.values) { value in
                RoomValueLine(title: value.title, value: value.value)
            }
            if let issue = row.issueText {
                Label(issue, systemImage: "exclamationmark.triangle.fill")
                    .font(.retroBody)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(row.notes, id: \.self) { note in
                RoomListFootnote(text: note)
            }
        }
        .foregroundStyle(RetroColor.text)
        .frame(maxWidth: .infinity, minHeight: RetroMetrics.minimumHitTarget, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spokenText)
    }
}

struct FinishEstimateTotalView: View {
    let total: FinishEstimateTotalRow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(total.amounts.enumerated()), id: \.offset) { index, amount in
                RoomValueLine(title: index == 0 ? total.title : "", value: amount, isEmphasized: true)
            }
            if let incomplete = total.incompleteText {
                Label(incomplete, systemImage: "exclamationmark.triangle")
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: RetroMetrics.minimumHitTarget, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(total.spokenText)
    }
}
