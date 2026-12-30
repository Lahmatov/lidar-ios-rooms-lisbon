import SwiftUI
import ScanSpaceKit

/// "Layout checks": the distances the validator uses and which checks are on. Values are
/// shown in the user's length unit and kept within the ranges of `LayoutValidatorSettings`.
/// A page of the Settings dialog: group boxes with retro steppers and check boxes.
struct LayoutValidatorSettingsSection: View {
    @Bindable var viewModel: SettingsViewModel

    @Environment(\.locale) private var locale

    private static let stepMeters = 0.05

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
            distancesGroup
            checksGroup
            footer
        }
    }

    // MARK: Groups

    private var distancesGroup: some View {
        RetroGroupBox("Distances") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                distanceRow(
                    "Walking space",
                    hint: "Narrowest gap a person can walk through.",
                    keyPath: \.minClearanceMeters,
                    range: LayoutValidatorSettings.minClearanceRange
                )
                distanceRow(
                    "Window height",
                    hint: "Furniture taller than this must not block a window.",
                    keyPath: \.windowHeightThresholdMeters,
                    range: LayoutValidatorSettings.windowHeightThresholdRange
                )
                distanceRow(
                    "Window distance",
                    hint: "How far tall furniture must stay from a window.",
                    keyPath: \.windowDistanceMeters,
                    range: LayoutValidatorSettings.windowDistanceRange
                )
                distanceRow(
                    "Access space",
                    hint: "Free space needed in front of beds and sofas.",
                    keyPath: \.accessDepthMeters,
                    range: LayoutValidatorSettings.accessDepthRange
                )
            }
        }
    }

    private var checksGroup: some View {
        RetroGroupBox("Checks") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                ForEach(LayoutValidationCheck.allCases) { check in
                    VStack(alignment: .leading, spacing: RetroMetrics.spacingTight) {
                        Toggle(check.title, isOn: checkBinding(check))
                            .toggleStyle(.retroCheckbox)
                        Text(verbatim: check.detail)
                            .font(.retroSmall)
                            .foregroundStyle(RetroColor.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button("Reset to Defaults") { viewModel.resetLayoutValidator() }
                    .buttonStyle(.retro)
                    .disabled(viewModel.isLayoutValidatorDefault)
            }
        }
    }

    private var footer: some View {
        Text("The AI assistant checks every proposal against these rules and asks Claude to fix problems.")
            .font(.retroSmall)
            .foregroundStyle(RetroColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Rows

    private func distanceRow(
        _ title: String,
        hint: String,
        keyPath: WritableKeyPath<LayoutValidatorSettings, Double>,
        range: ClosedRange<Double>
    ) -> some View {
        let binding = Binding<Double>(
            get: { viewModel.layoutValidator[keyPath: keyPath] },
            set: { newValue in
                var settings = viewModel.layoutValidator
                settings[keyPath: keyPath] = newValue
                viewModel.layoutValidator = settings
            }
        )
        let text = viewModel.lengthUnit.format(meters: binding.wrappedValue, locale: locale)
        return VStack(alignment: .leading, spacing: RetroMetrics.spacingTight) {
            RetroStepper(title, value: binding, in: range, step: Self.stepMeters, valueText: text)
            Text(hint)
                .font(.retroSmall)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func checkBinding(_ check: LayoutValidationCheck) -> Binding<Bool> {
        Binding(
            get: { viewModel.layoutValidator.isEnabled(check) },
            set: { viewModel.setValidatorCheck(check, isEnabled: $0) }
        )
    }
}
