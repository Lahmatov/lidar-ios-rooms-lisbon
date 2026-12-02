import SwiftUI
import ScanSpaceKit

struct SettingsScreen: View {
    @Bindable var viewModel: SettingsViewModel

    @State private var confirmingDelete = false
    @FocusState private var focusedField: Field?

    private enum Field { case apiKey, model }

    var body: some View {
        NavigationStack {
            Form {
                apiKeySection
                modelSection
                unitsSection
                LayoutValidatorSettingsSection(viewModel: viewModel)
                storageSection
                aboutSection
            }
            .navigationTitle("Settings")
            .onChange(of: focusedField) { old, _ in
                if old == .model { viewModel.commitModelName() }
            }
            .confirmationDialog(
                "Remove the API key from this device?",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Remove key", role: .destructive) { viewModel.deleteAPIKey() }
            }
        }
    }

    // MARK: Sections

    private var apiKeySection: some View {
        Section {
            LabeledContent("Status") {
                if let masked = viewModel.maskedAPIKey {
                    Label(masked, systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .monospaced()
                } else {
                    Label("Not set", systemImage: "xmark.seal")
                        .foregroundStyle(.secondary)
                }
            }

            SecureField(viewModel.hasAPIKey ? "Paste a new key to replace" : "sk-ant-…", text: $viewModel.apiKeyInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.password)
                .focused($focusedField, equals: .apiKey)
                .submitLabel(.done)
                .onSubmit { viewModel.saveAPIKey() }

            if let warning = viewModel.apiKeyFormatWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            Button("Save key") {
                focusedField = nil
                viewModel.saveAPIKey()
            }
            .disabled(!viewModel.canSaveAPIKey)

            if viewModel.hasAPIKey {
                Button("Remove key", role: .destructive) { confirmingDelete = true }
            }

            statusView
        } header: {
            Text("Claude API key")
        } footer: {
            Text("Stored only in this device's Keychain (not synced, never written to files or logs). Used for the IKEA “add by link” and the AI layout assistant.")
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch viewModel.status {
        case .none:
            EmptyView()
        case .info(let message):
            Label(message, systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .error(let message):
            Label(message, systemImage: "exclamationmark.octagon")
                .font(.footnote)
                .foregroundStyle(.red)
        }
    }

    private var modelSection: some View {
        Section {
            TextField("Model", text: $viewModel.modelNameInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .monospaced()
                .focused($focusedField, equals: .model)
                .submitLabel(.done)
                .onSubmit { viewModel.commitModelName() }
            if !viewModel.isDefaultModel {
                Button("Reset to \(AppSettings.defaultClaudeModel)") {
                    focusedField = nil
                    viewModel.resetModelName()
                }
            }
        } header: {
            Text("Claude model")
        } footer: {
            Text("Model id sent to the Messages API. Leave empty to use the default.")
        }
    }

    private var unitsSection: some View {
        Section("Units") {
            Picker("Length", selection: $viewModel.lengthUnit) {
                ForEach(LengthUnit.allCases) { unit in
                    Text(unit.symbol).tag(unit)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var storageSection: some View {
        Section {
            LabeledContent("Location", value: "Files › On My iPhone › ScanSpace")
        } header: {
            Text("Storage")
        } footer: {
            Text("Each scan is a folder with a meta.json. Deleting the app deletes all scans — copy them out via the Files app first.")
        }
    }

    private var aboutSection: some View {
        Section("About") {
            LabeledContent("Version", value: Self.versionString)
        }
    }

    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

#Preview {
    SettingsScreen(viewModel: SettingsViewModel(
        secrets: InMemorySecretStore(),
        settingsStore: InMemorySettingsStore()
    ))
}
