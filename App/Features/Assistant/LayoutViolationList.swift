import SwiftUI
import ScanSpaceKit

/// The problems the validator found in a proposal, grouped by kind. This list is the
/// non-visual equivalent of the highlights on the plan: every row names the items
/// involved, so nothing depends on colour.
///
/// Phase 7: drawn from `ProposalReview.Checks` (grouped once per proposal), as a white
/// list box with a warning icon per row.
struct LayoutViolationList: View {
    let checks: ProposalReview.Checks

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            header
            if !checks.groups.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(checks.groups) { group in
                        Text(verbatim: group.title)
                            .font(.retroCaption)
                            .padding(.horizontal, 8)
                            .padding(.top, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .retroListRow()
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.rows) { row in
                            ViolationRowView(row: row)
                        }
                    }
                }
                .retroListBox()
            }
            Text(verbatim: checks.roundsText)
                .font(.retroSmall)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if checks.isCatalogTruncated {
                Label("Your catalog is large, so Claude saw only part of it.", systemImage: "info.circle")
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: RetroMetrics.spacing) {
            RetroMessageIcon(kind: checks.problemCount == 0 ? .info : .warning)
            Text(verbatim: checks.headerText)
                .font(.retroCaption)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(checks.headerText)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One problem: a warning icon and the description; one VoiceOver element that also
/// names the kind.
private struct ViolationRowView: View {
    let row: ProposalReview.ViolationRow

    var body: some View {
        HStack(alignment: .top, spacing: RetroMetrics.spacing) {
            RetroMessageIcon(kind: .warning)
            Text(verbatim: row.text)
                .font(.retroBody)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(minHeight: RetroMetrics.minimumHitTarget, alignment: .leading)
        .retroListRow()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
    }
}
