import SwiftUI
import ScanSpaceKit

/// One number of the property panel: title, decimal-pad field and unit. The text lives in
/// the typing session; it is applied on Return, when the keyboard goes away and when the
/// user does anything else. A refused text stays, with the reason under it.
struct PlanEditValueField: View {
    let row: PlanEditPropertyRow
    let selection: PlanEditSelection?
    let typing: PlanEditTypingSession
    let focus: FocusState<PlanEditField?>.Binding
    let onSubmit: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let fieldWidth: CGFloat = 130

    var body: some View {
        let refusal = typing.refusal(for: row.field)
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RetroMetrics.spacingSmall))
            : AnyLayout(HStackLayout(spacing: RetroMetrics.spacing))
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            layout {
                Text(row.title)
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: isStacked ? nil : .infinity, alignment: .leading)
                    // The field's own label says it.
                    .accessibilityHidden(true)
                HStack(spacing: RetroMetrics.spacingSmall) {
                    field(refusal: refusal)
                        .frame(maxWidth: isStacked ? .infinity : Self.fieldWidth)
                    Text(row.unitSymbol)
                        .font(.retroBody)
                        .foregroundStyle(RetroColor.text)
                        .accessibilityHidden(true)
                }
            }
            if let refusal {
                FinishProblemLabel(text: refusal)
            }
        }
    }

    private func field(refusal: String?) -> some View {
        let row = self.row
        let typing = self.typing
        let selection = self.selection
        return TextField(
            "0",
            text: Binding(
                get: { typing.text(for: row.field, shown: row.text) },
                set: { typing.type($0, for: row.field, shown: row.text, selection: selection) }
            )
        )
        .keyboardType(.decimalPad)
        .multilineTextAlignment(.trailing)
        .monospacedDigit()
        .submitLabel(.done)
        .onSubmit(onSubmit)
        .focused(focus, equals: row.field)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityHint(refusal.map { "Problem: " + $0 } ?? "")
        .retroTextField()
    }
}
