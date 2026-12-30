import SwiftUI
import ScanSpaceKit

/// A labelled decimal-pad field over a stored value. It keeps the typed text, commits
/// every usable value and shows a hint while the text is not one.
struct FinishNumberField: View {
    let title: String
    let stored: Double
    let unit: FinishFieldUnit
    let range: ClosedRange<Double>
    /// The default of this value is a low-confidence estimate.
    let isEstimate: Bool
    let onCommit: (Double) -> Void
    let onEndEditing: () -> Void

    @State private var text = ""
    @State private var hint: String?
    @FocusState private var isFocused: Bool
    @Environment(\.locale) private var locale

    init(
        title: String,
        stored: Double,
        unit: FinishFieldUnit,
        range: ClosedRange<Double>,
        isEstimate: Bool = false,
        onCommit: @escaping (Double) -> Void,
        onEndEditing: @escaping () -> Void = {}
    ) {
        self.title = title
        self.stored = stored
        self.unit = unit
        self.range = range
        self.isEstimate = isEstimate
        self.onCommit = onCommit
        self.onEndEditing = onEndEditing
    }

    private var label: String {
        var label = title
        if !unit.symbol.isEmpty { label += " (\(unit.symbol))" }
        if isEstimate { label += " (estimate)" }
        return label
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Text(label)
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .focused($isFocused)
                .accessibilityLabel(label)
                .accessibilityHint(hint.map { "Problem: " + $0 } ?? "")
                .retroTextField()
            if let hint {
                FinishProblemLabel(text: hint)
            }
        }
        .onAppear { showStored() }
        .onChange(of: text) { _, newText in typed(newText) }
        // Undo, redo or another device setting changed the value behind the field.
        .onChange(of: stored) { _, _ in
            if FinishFieldValues.parse(text, unit: unit, range: range) != .value(stored) { showStored() }
        }
        .onChange(of: unit) { _, _ in showStored() }
        .onChange(of: isFocused) { _, focused in
            if !focused { onEndEditing() }
        }
    }

    private func showStored() {
        text = FinishFieldValues.text(stored, unit: unit, locale: locale)
        hint = nil
    }

    private func typed(_ newText: String) {
        // The formatted (possibly rounded) stored value is not an edit.
        if newText == FinishFieldValues.text(stored, unit: unit, locale: locale) {
            hint = nil
            return
        }
        let result = FinishFieldValues.parse(newText, unit: unit, range: range)
        hint = FinishFieldValues.hint(for: result, unit: unit, range: range, locale: locale)
        if case .value(let value) = result, value != stored { onCommit(value) }
    }
}

/// A problem under a field: an icon and text, so it is not shown by colour alone.
struct FinishProblemLabel: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.retroSmall)
            .foregroundStyle(RetroColor.errorText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Problem: \(text)")
    }
}
