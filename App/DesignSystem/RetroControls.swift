import SwiftUI
import ScanSpaceKit

// MARK: Checkbox

/// A `Toggle` drawn as a check box: a sunken white square with a black check mark.
/// VoiceOver still gets a switch with the toggle's own label and value.
///
/// ```swift
/// Toggle("Snap to walls", isOn: $snaps).toggleStyle(.retroCheckbox)
/// ```
struct RetroCheckboxToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        RetroCheckboxBody(configuration: configuration)
    }
}

extension ToggleStyle where Self == RetroCheckboxToggleStyle {
    static var retroCheckbox: RetroCheckboxToggleStyle { RetroCheckboxToggleStyle() }
}

private struct RetroCheckboxBody: View {
    let configuration: ToggleStyleConfiguration

    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .body) private var boxSide: CGFloat = 20

    var body: some View {
        HStack(alignment: .center, spacing: RetroMetrics.spacing) {
            ZStack {
                if configuration.isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: boxSide * 0.6, weight: .heavy))
                        .foregroundStyle(isEnabled ? RetroColor.text : RetroColor.disabledText)
                }
            }
            .frame(width: boxSide, height: boxSide)
            .retroBevel(.sunken, fill: isEnabled ? RetroColor.window : RetroColor.face)

            configuration.label
                .font(.retroBody)
                .foregroundStyle(isEnabled ? RetroColor.text : RetroColor.disabledText)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .frame(minHeight: RetroMetrics.minimumHitTarget)
        .contentShape(Rectangle())
        .onTapGesture {
            guard isEnabled else { return }
            configuration.isOn.toggle()
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

// MARK: Radio buttons

/// One choice of a `RetroRadioGroup`.
struct RetroRadioOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String

    var id: Value { value }

    init(_ title: String, value: Value) {
        self.title = title
        self.value = value
    }
}

/// Mutually exclusive choices as classic radio buttons, one per line. The selected option
/// shows a filled dot and is marked as selected for VoiceOver.
struct RetroRadioGroup<Value: Hashable>: View {
    private let title: String
    @Binding private var selection: Value
    private let options: [RetroRadioOption<Value>]

    @ScaledMetric(relativeTo: .body) private var circleSide: CGFloat = 20

    /// - Parameter title: read by VoiceOver as the group's label (not drawn; put the
    ///   group in a `RetroGroupBox` for a visible caption).
    init(_ title: String, selection: Binding<Value>, options: [RetroRadioOption<Value>]) {
        self.title = title
        self._selection = selection
        self.options = options
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(options) { option in
                row(option)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func row(_ option: RetroRadioOption<Value>) -> some View {
        let isSelected = option.value == selection
        return Button {
            selection = option.value
        } label: {
            HStack(spacing: RetroMetrics.spacing) {
                ZStack {
                    Circle().fill(RetroColor.window)
                    Circle().strokeBorder(RetroColor.shadow, lineWidth: 2)
                    if isSelected {
                        Circle().fill(RetroColor.text).padding(circleSide * 0.3)
                    }
                }
                .frame(width: circleSide, height: circleSide)
                Text(option.title)
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: RetroMetrics.minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: Text fields

extension View {
    /// A `TextField`, `SecureField` or `TextEditor` as a sunken white field, 44 pt tall
    /// at least. Keeps the field's own label and traits.
    func retroTextField(font: Font = .retroBody) -> some View {
        self.textFieldStyle(.plain)
            .font(font)
            .foregroundStyle(RetroColor.text)
            .tint(RetroColor.accent)
            .padding(.horizontal, RetroMetrics.insetPadding + retroBorderWidth(.sunken))
            .frame(minHeight: RetroMetrics.minimumHitTarget)
            .retroBevel(.sunken, fill: RetroColor.window)
    }
}

// MARK: Progress

/// A determinate `ProgressView` as a sunken bar of navy blocks; without a value the
/// blocks travel in steps (still when Reduce Motion is on).
///
/// ```swift
/// ProgressView("Building mesh", value: fraction).progressViewStyle(.retro)
/// ```
struct RetroProgressViewStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            if let label = configuration.label {
                label.font(.retroBody).foregroundStyle(RetroColor.text)
            }
            RetroProgressBar(fraction: configuration.fractionCompleted)
            if let valueLabel = configuration.currentValueLabel {
                valueLabel.font(.retroSmall).foregroundStyle(RetroColor.text)
            }
        }
        // One element: the label and the value, so VoiceOver does not read a bare bar.
        .accessibilityElement(children: .combine)
        .accessibilityValue(RetroProgressBar.accessibilityValue(for: configuration.fractionCompleted))
    }
}

extension ProgressViewStyle where Self == RetroProgressViewStyle {
    static var retro: RetroProgressViewStyle { RetroProgressViewStyle() }
}

/// The bar of `RetroProgressViewStyle`, usable on its own. Decorative for VoiceOver: the
/// `ProgressView` (or the caller) carries the value.
struct RetroProgressBar: View {
    /// `0...1`, or `nil` for "busy".
    var fraction: Double?

    @ScaledMetric(relativeTo: .body) private var barHeight: CGFloat = 20
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Seconds per step of the busy pattern.
    private static let busyStep: TimeInterval = 0.25
    private static let busyBlockCount = 4

    /// What VoiceOver reads for the bar: "42 percent", or "In progress" without a value.
    /// A fraction outside `0...1` is clamped and a non-finite one counts as 0.
    nonisolated static func accessibilityValue(for fraction: Double?) -> String {
        guard let fraction else { return "In progress" }
        let clamped: Double = fraction.isFinite ? Swift.min(Swift.max(fraction, 0), 1) : 0
        let percent = Int((clamped * 100).rounded())
        return "\(percent) percent"
    }

    var body: some View {
        Group {
            if fraction == nil, !reduceMotion {
                TimelineView(.periodic(from: .now, by: Self.busyStep)) { timeline in
                    let phase = Int(timeline.date.timeIntervalSinceReferenceDate / Self.busyStep)
                    blocks(phase: phase)
                }
            } else {
                blocks(phase: 0)
            }
        }
        .frame(height: barHeight)
        .padding(retroBorderWidth(.sunken) + 1)
        .retroBevel(.sunken, fill: RetroColor.face)
        .accessibilityHidden(true)
    }

    private func blocks(phase: Int) -> some View {
        let fraction = self.fraction
        let busyBlockCount = Self.busyBlockCount
        return Canvas { context, size in
            let blockWidth = Swift.max(4, (size.height * 0.6).rounded())
            let gap: CGFloat = 2
            let pitch = blockWidth + gap
            let total = Swift.max(1, Int(((size.width + gap) / pitch).rounded(.down)))
            let filled: Range<Int>
            if let fraction {
                let clamped = fraction.isFinite ? Swift.min(Swift.max(fraction, 0), 1) : 0
                filled = 0..<Int((clamped * Double(total)).rounded())
            } else {
                let start = phase % total
                filled = start..<(start + busyBlockCount)
            }
            for index in filled {
                let x = CGFloat(index % total) * pitch
                let rect = CGRect(x: x, y: 0, width: blockWidth, height: size.height)
                context.fill(Path(rect), with: .color(RetroColor.progress))
            }
        }
    }
}

// MARK: Tabs

/// One tab of a `RetroTabStrip`.
struct RetroTabItem<Value: Hashable>: Identifiable {
    let value: Value
    let title: String

    var id: Value { value }

    init(_ title: String, value: Value) {
        self.title = title
        self.value = value
    }
}

/// A segmented choice drawn as classic tabs: the selected tab is raised and joins the
/// page below it. Scrolls sideways when the tabs do not fit (large text).
///
/// ```swift
/// RetroTabStrip("View", selection: $mode, tabs: [.init("2D plan", value: .plan2D), .init("3D", value: .model3D)])
/// ```
struct RetroTabStrip<Value: Hashable>: View {
    private let title: String
    @Binding private var selection: Value
    private let tabs: [RetroTabItem<Value>]

    /// - Parameter title: VoiceOver label of the strip (what a `Picker` with this title would read).
    init(_ title: String, selection: Binding<Value>, tabs: [RetroTabItem<Value>]) {
        self.title = title
        self._selection = selection
        self.tabs = tabs
    }

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let line = CGFloat(PixelAlignment.lineWidth(points: Double(RetroMetrics.lineWidth), scale: Double(displayScale)))
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(tabs) { tab in
                    tabButton(tab, overlap: line)
                }
            }
            .padding(.horizontal, RetroMetrics.spacingTight)
        }
        // The strip sits one line over the page below it, so the selected tab covers the
        // page's lit top edge and the two read as one piece of paper.
        .padding(.bottom, -line)
        .zIndex(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func tabButton(_ tab: RetroTabItem<Value>, overlap: CGFloat) -> some View {
        let isSelected = tab.value == selection
        return Button {
            selection = tab.value
        } label: {
            Text(tab.title)
                .font(isSelected ? .retroCaption : .retroBody)
                .foregroundStyle(RetroColor.text)
                .lineLimit(1)
                .padding(.horizontal, RetroMetrics.buttonHorizontalPadding)
                .padding(.top, isSelected ? RetroMetrics.windowPadding : RetroMetrics.insetPadding)
                .padding(.bottom, RetroMetrics.insetPadding + overlap)
                .frame(minHeight: (isSelected ? RetroMetrics.minimumHitTarget : RetroMetrics.minimumHitTarget - 4) + overlap)
                .background { RetroTabBackground(isSelected: isSelected, overlap: overlap) }
                .frame(minWidth: RetroMetrics.minimumHitTarget, minHeight: RetroMetrics.minimumHitTarget, alignment: .bottom)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The classic tab outline: lit left and top edges with the corners cut by one line, a
/// shaded right edge, open at the bottom when selected (an unselected tab keeps the page's
/// lit top line under it). The last `overlap` of the height is the part over the page.
private struct RetroTabBackground: View {
    let isSelected: Bool
    let overlap: CGFloat

    var body: some View {
        let isSelected = self.isSelected
        let line = overlap
        Canvas { context, size in
            let width = size.width
            let height = size.height
            let bodyHeight = height - line
            if isSelected {
                context.fill(Path(CGRect(x: 0, y: 0, width: width, height: height)), with: .color(RetroColor.face))
            } else {
                context.fill(Path(CGRect(x: 0, y: 0, width: width, height: bodyHeight)), with: .color(RetroColor.face))
            }
            let top = CGRect(x: 2 * line, y: 0, width: width - 4 * line, height: line)
            let topLeftStep = CGRect(x: line, y: line, width: line, height: line)
            let left = CGRect(x: 0, y: 2 * line, width: line, height: bodyHeight - 2 * line)
            let rightInner = CGRect(x: width - 2 * line, y: 2 * line, width: line, height: bodyHeight - 2 * line)
            let rightOuter = CGRect(x: width - line, y: 2 * line, width: line, height: bodyHeight - 2 * line)
            context.fill(Path(top), with: .color(RetroColor.highlight))
            context.fill(Path(topLeftStep), with: .color(RetroColor.highlight))
            context.fill(Path(left), with: .color(RetroColor.highlight))
            context.fill(Path(rightInner), with: .color(RetroColor.shadow))
            context.fill(Path(rightOuter), with: .color(RetroColor.darkShadow))
            let topRightStep = CGRect(x: width - 2 * line, y: line, width: line, height: line)
            context.fill(Path(topRightStep), with: .color(RetroColor.darkShadow))
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// The page under a `RetroTabStrip`: a raised panel whose lit top edge the selected
    /// tab covers. Put the strip and the page in a `VStack(spacing: 0)`.
    func retroTabPage(padding: CGFloat = RetroMetrics.windowPadding) -> some View {
        self.frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(padding + retroBorderWidth(.raised))
            .retroBevel(.raised, fill: RetroColor.face)
    }
}

// MARK: Stepper and slider

/// A stepper in the classic style: the value in a sunken field with two small raised
/// buttons. VoiceOver gets one adjustable element with `title` and `valueText`.
struct RetroStepper: View {
    private let title: String
    private let valueText: String
    private let canDecrement: Bool
    private let canIncrement: Bool
    private let onDecrement: () -> Void
    private let onIncrement: () -> Void

    init(
        _ title: String,
        valueText: String,
        canDecrement: Bool = true,
        canIncrement: Bool = true,
        onDecrement: @escaping () -> Void,
        onIncrement: @escaping () -> Void
    ) {
        self.title = title
        self.valueText = valueText
        self.canDecrement = canDecrement
        self.canIncrement = canIncrement
        self.onDecrement = onDecrement
        self.onIncrement = onIncrement
    }

    /// A stepper over a number: `value` moves by `step` inside `range`.
    init(
        _ title: String,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double,
        valueText: String
    ) {
        let current = value.wrappedValue
        self.init(
            title,
            valueText: valueText,
            canDecrement: current > range.lowerBound,
            canIncrement: current < range.upperBound,
            onDecrement: { value.wrappedValue = Swift.max(range.lowerBound, value.wrappedValue - step) },
            onIncrement: { value.wrappedValue = Swift.min(range.upperBound, value.wrappedValue + step) }
        )
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RetroMetrics.spacing) {
                titleText
                Spacer(minLength: RetroMetrics.spacingSmall)
                valueField
                stepButtons
            }
            // Large text: the title gets its own line.
            VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                titleText
                HStack(spacing: RetroMetrics.spacing) {
                    valueField
                    Spacer(minLength: RetroMetrics.spacingSmall)
                    stepButtons
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(valueText)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                if canIncrement { onIncrement() }
            case .decrement:
                if canDecrement { onDecrement() }
            @unknown default:
                break
            }
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.retroBody)
            .foregroundStyle(RetroColor.text)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var valueField: some View {
        Text(valueText)
            .font(.retroMono)
            .foregroundStyle(RetroColor.text)
            .lineLimit(1)
            .retroInsetPanel(padding: RetroMetrics.spacingSmall)
    }

    private var stepButtons: some View {
        HStack(spacing: RetroMetrics.spacingSmall) {
            Button(action: onDecrement) {
                Image(systemName: "minus").font(.caption.weight(.heavy))
            }
            .buttonStyle(.retro)
            .disabled(!canDecrement)
            Button(action: onIncrement) {
                Image(systemName: "plus").font(.caption.weight(.heavy))
            }
            .buttonStyle(.retro)
            .disabled(!canIncrement)
        }
    }
}

/// A slider with the navy tint. Callers add the accessibility label and value exactly as
/// for a system `Slider` (it is one, so VoiceOver and Dynamic Type behave as before).
struct RetroSlider: View {
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let step: Double?

    init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil) {
        self._value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        Group {
            if let step {
                Slider(value: $value, in: range, step: step)
            } else {
                Slider(value: $value, in: range)
            }
        }
        .tint(RetroColor.accent)
        .frame(minHeight: RetroMetrics.minimumHitTarget)
    }
}

/// State holder of the controls preview.
private struct RetroControlsPreview: View {
    @State private var isOn = true
    @State private var choice = 1
    @State private var tab = 0
    @State private var amount = 0.4
    @State private var text = "claude-sonnet-5-5"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RetroTabStrip("View", selection: $tab, tabs: [RetroTabItem("2D plan", value: 0), RetroTabItem("3D", value: 1)])
            Toggle("Snap to walls", isOn: $isOn).toggleStyle(.retroCheckbox)
            RetroRadioGroup(
                "Units", selection: $choice, options: [RetroRadioOption("cm", value: 1), RetroRadioOption("mm", value: 2)]
            )
            TextField("Model", text: $text).retroTextField()
            ProgressView("Building mesh", value: amount).progressViewStyle(.retro)
            ProgressView().progressViewStyle(.retro)
            RetroStepper("Walking space", value: $amount, in: 0...1, step: 0.1, valueText: "\(Int(amount * 100)) cm")
            RetroSlider(value: $amount, in: 0...1)
        }
        .padding()
        .background(RetroColor.face)
    }
}

#Preview("Controls") {
    RetroControlsPreview()
}
