import SwiftUI
import ScanSpaceKit

/// The problems the validator found in a proposal, grouped by kind. This list is the
/// non-visual equivalent of the highlights on the plan: every row names the items
/// involved, so nothing depends on colour.
struct LayoutViolationList: View {
    let outcome: LayoutProposalOutcome

    var body: some View {
        let report = outcome.report
        VStack(alignment: .leading, spacing: 8) {
            header(count: report.count)
            ForEach(groups(of: report), id: \.kind) { group in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: group.kind.title)
                        .font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.violations) { violation in
                        row(violation)
                    }
                }
            }
            Text(verbatim: roundsText)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if outcome.isCatalogTruncated {
                Label("Your catalog is large, so Claude saw only part of it.", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Pieces

    private func header(count: Int) -> some View {
        let text = Self.headerText(count: count)
        return Label {
            Text(verbatim: text).font(.headline)
        } icon: {
            Image(systemName: count == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(count == 0 ? Color.green : Color.orange)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isHeader)
    }

    private func row(_ violation: LayoutViolation) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(verbatim: violation.userDescription)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(violation.kind.title): \(violation.userDescription)")
    }

    // MARK: Text

    static func headerText(count: Int) -> String {
        switch count {
        case 0: "No problems found"
        case 1: "1 problem remains"
        default: "\(count) problems remain"
        }
    }

    private var roundsText: String {
        let tries = outcome.rounds.count
        let triesText = tries == 1 ? "1 try" : "\(tries) tries"
        switch outcome.termination {
        case .valid:
            return "Checked after \(triesText)."
        case .roundLimitReached:
            return "Claude used all \(triesText) and this is the best result."
        case .interrupted(let error):
            let reason = error.errorDescription ?? "The request failed."
            return "Stopped after \(triesText): \(reason)"
        }
    }

    // MARK: Grouping

    private struct Group {
        let kind: LayoutViolationKind
        let violations: [LayoutViolation]
    }

    /// Keeps the report's order (kind order first), one group per kind.
    private func groups(of report: LayoutValidationReport) -> [Group] {
        var order: [LayoutViolationKind] = []
        var byKind: [LayoutViolationKind: [LayoutViolation]] = [:]
        for violation in report.violations {
            if byKind[violation.kind] == nil { order.append(violation.kind) }
            byKind[violation.kind, default: []].append(violation)
        }
        return order.map { Group(kind: $0, violations: byKind[$0] ?? []) }
    }
}
