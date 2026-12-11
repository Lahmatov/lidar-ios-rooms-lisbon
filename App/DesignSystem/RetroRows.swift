import SwiftUI

/// A label and a value on one line (stacked at large text sizes): the replacement of
/// `LabeledContent` in forms. VoiceOver reads one element, "label, value".
struct RetroValueRow: View {
    private let title: String
    private let value: String
    private let isMonospaced: Bool
    private let spokenValue: String?

    /// - Parameter spokenValue: what VoiceOver reads instead of `value` (a size as
    ///   "Width 2 m, depth …" instead of "2 × 1 × 1").
    init(_ title: String, value: String, isMonospaced: Bool = false, spokenValue: String? = nil) {
        self.title = title
        self.value = value
        self.isMonospaced = isMonospaced
        self.spokenValue = spokenValue
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: RetroMetrics.spacing) {
                titleText
                Spacer(minLength: RetroMetrics.windowPadding)
                valueText.multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: RetroMetrics.spacingTight) {
                titleText
                valueText.multilineTextAlignment(.leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(spokenValue ?? value)
    }

    private var titleText: some View {
        Text(title)
            .font(.retroBody)
            .foregroundStyle(RetroColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var valueText: some View {
        Text(value)
            .font(isMonospaced ? .retroMono : .retroBody)
            .foregroundStyle(RetroColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A drop-down list: a label and a sunken field with an arrow button that opens the
/// system menu. Replaces a menu-style `Picker`. Disabled it greys out and does not open.
///
/// ```swift
/// RetroMenuPicker("Category", selection: $category, options: categories.map { RetroRadioOption($0.displayName, value: $0) })
/// ```
struct RetroMenuPicker<Value: Hashable>: View {
    private let title: String
    @Binding private var selection: Value
    private let options: [RetroRadioOption<Value>]

    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, selection: Binding<Value>, options: [RetroRadioOption<Value>]) {
        self.title = title
        self._selection = selection
        self.options = options
    }

    private var selectedTitle: String {
        options.first { $0.value == selection }?.title ?? ""
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RetroMetrics.spacing) {
                titleText
                Spacer(minLength: RetroMetrics.windowPadding)
                menu
            }
            VStack(alignment: .leading, spacing: 4) {
                titleText
                menu
            }
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.retroBody)
            .foregroundStyle(isEnabled ? RetroColor.text : RetroColor.disabledText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var menu: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options) { option in
                    Text(option.title).tag(option.value)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Text(selectedTitle)
                    .font(.retroBody)
                    .foregroundStyle(isEnabled ? RetroColor.text : RetroColor.disabledText)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(isEnabled ? RetroColor.text : RetroColor.disabledText)
                    .padding(4)
                    .retroBevel(.raised, fill: RetroColor.face)
            }
            .padding(.horizontal, 6 + retroBorderWidth(.sunken))
            .frame(minHeight: RetroMetrics.minimumHitTarget)
            .retroBevel(.sunken, fill: isEnabled ? RetroColor.window : RetroColor.face)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(selectedTitle)
    }
}
