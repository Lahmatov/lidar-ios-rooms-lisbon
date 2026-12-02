import SwiftUI
import ScanSpaceKit

/// "Layout checks": the distances the validator uses and which checks are on. Values are
/// shown in the user's length unit and kept within the ranges of `LayoutValidatorSettings`.
struct LayoutValidatorSettingsSection: View {
    @Bindable var viewModel: SettingsViewModel

    @Environment(\.locale) private var locale

    private static let stepMeters = 0.05

    var body: some View {
        Section {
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
            ForEach(LayoutValidationCheck.allCases) { check in
                VStack(alignment: .leading, spacing: 2) {
                    Toggle(check.title, isOn: checkBinding(check))
                        .frame(minHeight: 44)
                    Text(verbatim: check.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Button("Reset to defaults") { viewModel.resetLayoutValidator() }
                .disabled(viewModel.isLayoutValidatorDefault)
        } header: {
            Text("Layout checks")
        } footer: {
            Text("The AI assistant checks every proposal against these rules and asks Claude to fix problems.")
        }
    }

    private func distanceRow(
        _ title: LocalizedStringKey,
        hint: LocalizedStringKey,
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
        return VStack(alignment: .leading, spacing: 2) {
            Stepper(value: binding, in: range, step: Self.stepMeters) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(title)
                        Spacer(minLength: 8)
                        Text(verbatim: text).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading) {
                        Text(title)
                        Text(verbatim: text).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(minHeight: 44)
            .accessibilityValue(text)
            Text(hint)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func checkBinding(_ check: LayoutValidationCheck) -> Binding<Bool> {
        Binding(
            get: { viewModel.layoutValidator.isEnabled(check) },
            set: { viewModel.setValidatorCheck(check, isEnabled: $0) }
        )
    }
}
