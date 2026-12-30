import SwiftUI
import ScanSpaceKit

/// The push button: raised at rest; pressed it is sunken and its label moves one point
/// down and right; disabled it shows etched grey text. The tappable area is at least
/// 44 x 44 pt even when the drawn button is smaller.
///
/// ```swift
/// Button("OK") { … }.buttonStyle(.retroDefault)
/// Button("Cancel") { … }.buttonStyle(.retro)
/// Button("Undo", systemImage: "arrow.uturn.backward") { … }.buttonStyle(.retroToolbar)
/// ```
struct RetroButtonStyle: ButtonStyle {
    enum Kind: Sendable {
        /// Raised push button.
        case normal
        /// The dialog's default action: raised inside a dark outline.
        case defaultAction
        /// Menu-like toolbar button: flat, raises while pressed, stays sunken while `isOn`.
        case toolbar
        /// Small square button of a title bar.
        case titleBar
    }

    var kind: Kind = .normal
    /// Draws the button pressed-in (the active taskbar section, a toggled tool).
    var isOn = false
    /// Stretches the button to the available width.
    var fillsWidth = false

    func makeBody(configuration: Configuration) -> some View {
        RetroButtonBody(configuration: configuration, kind: kind, isOn: isOn, fillsWidth: fillsWidth)
    }
}

extension ButtonStyle where Self == RetroButtonStyle {
    static var retro: RetroButtonStyle { RetroButtonStyle() }
    static var retroDefault: RetroButtonStyle { RetroButtonStyle(kind: .defaultAction) }
    static var retroToolbar: RetroButtonStyle { RetroButtonStyle(kind: .toolbar) }

    static func retro(
        _ kind: RetroButtonStyle.Kind, isOn: Bool = false, fillsWidth: Bool = false
    ) -> RetroButtonStyle {
        RetroButtonStyle(kind: kind, isOn: isOn, fillsWidth: fillsWidth)
    }
}

private struct RetroButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: RetroButtonStyle.Kind
    let isOn: Bool
    let fillsWidth: Bool

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let isPressed = configuration.isPressed
        let isDown = isPressed || isOn
        label
            .offset(x: isDown ? RetroMetrics.pressOffset : 0, y: isDown ? RetroMetrics.pressOffset : 0)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(minWidth: minimumDrawnSide, minHeight: minimumDrawnSide)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .retroBevel(bevel(isPressed: isPressed), fill: RetroColor.face)
            .frame(
                minWidth: RetroMetrics.minimumHitTarget,
                maxWidth: fillsWidth ? .infinity : nil,
                minHeight: RetroMetrics.minimumHitTarget
            )
            .contentShape(Rectangle())
            .animation(nil, value: isDown)
    }

    /// Disabled: grey text over a white copy shifted by one point (the etched look).
    @ViewBuilder
    private var label: some View {
        if isEnabled {
            configuration.label
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .multilineTextAlignment(.center)
        } else {
            configuration.label
                .font(.retroBody)
                .foregroundStyle(RetroColor.disabledText)
                .multilineTextAlignment(.center)
                .background {
                    configuration.label
                        .font(.retroBody)
                        .foregroundStyle(RetroColor.highlight)
                        .multilineTextAlignment(.center)
                        .offset(x: 1, y: 1)
                        .accessibilityHidden(true)
                }
        }
    }

    private func bevel(isPressed: Bool) -> RetroBevelStyle {
        switch kind {
        case .normal, .titleBar:
            return isPressed || isOn ? .pressed : .raised
        case .defaultAction:
            return isPressed || isOn ? .pressed : .defaultRaised
        case .toolbar:
            if isOn { return .thinSunken }
            return isPressed ? .thinRaised : .flat
        }
    }

    private var horizontalPadding: CGFloat {
        switch kind {
        case .normal, .defaultAction: RetroMetrics.buttonHorizontalPadding
        case .toolbar: 8
        case .titleBar: 3
        }
    }

    private var verticalPadding: CGFloat {
        switch kind {
        case .normal, .defaultAction: RetroMetrics.buttonVerticalPadding
        case .toolbar: 6
        case .titleBar: 3
        }
    }

    private var minimumDrawnSide: CGFloat {
        switch kind {
        case .normal, .defaultAction: 32
        case .toolbar: 36
        case .titleBar: RetroMetrics.titleBarButtonSide
        }
    }
}
