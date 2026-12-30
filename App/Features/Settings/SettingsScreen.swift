import SwiftUI
import UIKit
import ScanSpaceKit

/// Settings as a tabbed properties dialog: General, Backup, AI, Layout checks, Diagnostics, About.
struct SettingsScreen: View {
    @Bindable var viewModel: SettingsViewModel
    let backup: BackupViewModel
    /// Scan counts already in memory for the performance report (`nil` for a list that was
    /// never loaded); the default knows none.
    var scanCounts: @MainActor () -> (objects: Int?, rooms: Int?) = { (objects: nil, rooms: nil) }

    @State private var tab = SettingsTab.general
    @State private var confirmingDelete = false
    /// Shown in the status bar after "Copy performance report".
    @State private var copyStatus: String?
    @FocusState private var focusedField: Field?

    private enum Field { case apiKey, model }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    RetroTabStrip(
                        "Settings page",
                        selection: $tab,
                        tabs: SettingsTab.allCases.map { RetroTabItem($0.title, value: $0) }
                    )
                    page
                        .retroTabPage()
                }
                .padding(RetroMetrics.windowPadding)
            }
            .scrollDismissesKeyboard(.interactively)
            .retroScreen()
            .navigationTitle("Settings")
            .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
            // Runs again when an import replaced the view model.
            .task(id: ObjectIdentifier(viewModel)) {
                viewModel.refreshAIDataSharingConsent()
                await viewModel.loadKeyState()
            }
            .onChange(of: focusedField) { old, _ in
                if old == .model { viewModel.commitModelName() }
            }
            .onChange(of: tab) { _, _ in
                copyStatus = nil
                // Consent may have been granted from the assistant since the page was shown.
                viewModel.refreshAIDataSharingConsent()
            }
            // NOTE: the consent window and the delete-key box are both full-screen covers;
            // two on one view conflict, so the consent window sits on the NavigationStack
            // below and the delete box stays here, on the stack's content.
            .retroMessageBox(
                "Delete the API key from this device?",
                isPresented: $confirmingDelete,
                kind: .question,
                actions: [
                    RetroMessageBoxAction("Delete", role: .destructive) { viewModel.deleteAPIKey() },
                    RetroMessageBoxAction("Cancel", role: .cancel),
                ]
            )
        }
        // White bar controls on navy (the system back chevron, if it is ever shown).
        .retroNavigationContainer()
        .aiConsentDialog(for: viewModel)
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .general: generalPage
        case .backup: BackupSettingsPage(model: backup)
        case .ai: aiPage
        case .layoutChecks: LayoutValidatorSettingsSection(viewModel: viewModel)
        case .diagnostics: diagnosticsPage
        case .about: aboutPage
        }
    }

    // MARK: General

    private var generalPage: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
            RetroGroupBox("Units") {
                RetroRadioGroup(
                    "Length",
                    selection: $viewModel.lengthUnit,
                    options: LengthUnit.allCases.map { RetroRadioOption($0.symbol, value: $0) }
                )
            }
            RetroGroupBox("Graphics quality") {
                VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                    RetroRadioGroup(
                        "Graphics quality",
                        selection: $viewModel.graphicsQuality,
                        options: GraphicsQuality.allCases.map { RetroRadioOption($0.displayName, value: $0) }
                    )
                    ForEach(GraphicsQuality.allCases) { quality in
                        Text("\(quality.displayName): \(quality.summary)")
                            .font(.retroSmall)
                            .foregroundStyle(RetroColor.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: AI

    private var aiPage: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
            AIDataSharingGroup(viewModel: viewModel)
            apiKeyGroup
            modelGroup
        }
    }

    private var apiKeyGroup: some View {
        RetroGroupBox("Claude API key") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                keyStatusRow
                // The title is the field's VoiceOver name; the prompt is only the placeholder.
                SecureField(
                    "Claude API key",
                    text: $viewModel.apiKeyInput,
                    prompt: Text(verbatim: viewModel.hasAPIKey ? "Paste a new key to replace" : "sk-ant-…")
                )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.password)
                    .focused($focusedField, equals: .apiKey)
                    .submitLabel(.done)
                    .onSubmit { viewModel.saveAPIKey() }
                    .retroTextField()
                if let warning = viewModel.apiKeyFormatWarning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.retroSmall)
                        .foregroundStyle(RetroColor.text)
                }
                keyButtons
                statusView
                Text("Stored only in this device's Keychain (not synced, never written to files or logs). The AI features are optional: add your own key here to use the IKEA “add by link” and the AI layout assistant.")
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var keyStatusRow: some View {
        HStack(spacing: RetroMetrics.spacing) {
            Text("Status").font(.retroBody).foregroundStyle(RetroColor.text)
            Spacer(minLength: RetroMetrics.spacingSmall)
            if let masked = viewModel.maskedAPIKey {
                Label(masked, systemImage: "checkmark.seal.fill")
                    .font(.retroMono)
                    .foregroundStyle(RetroColor.text)
            } else {
                Label("Not set", systemImage: "xmark.seal")
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var keyButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RetroMetrics.spacing) { keyButtonContent(fillsWidth: false) }
            VStack(spacing: RetroMetrics.spacing) { keyButtonContent(fillsWidth: true) }
        }
    }

    @ViewBuilder
    private func keyButtonContent(fillsWidth: Bool) -> some View {
        Button("Save Key") {
            focusedField = nil
            viewModel.saveAPIKey()
        }
        .buttonStyle(.retro(.defaultAction, fillsWidth: fillsWidth))
        .disabled(!viewModel.canSaveAPIKey)
        if viewModel.hasAPIKey {
            Button("Delete Key") { confirmingDelete = true }
                .buttonStyle(.retro(.normal, fillsWidth: fillsWidth))
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch viewModel.status {
        case .none:
            EmptyView()
        case .info(let message):
            Label(message, systemImage: "info.circle")
                .font(.retroSmall)
                .foregroundStyle(RetroColor.text)
        case .error(let message):
            Label(message, systemImage: "exclamationmark.octagon")
                .font(.retroSmall)
                .foregroundStyle(RetroColor.errorText)
        }
    }

    private var modelGroup: some View {
        RetroGroupBox("Claude model") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                TextField("Model", text: $viewModel.modelNameInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .model)
                    .submitLabel(.done)
                    .onSubmit { viewModel.commitModelName() }
                    .retroTextField(font: .retroMono)
                if !viewModel.isDefaultModel {
                    Button("Reset to \(AppSettings.defaultClaudeModel)") {
                        focusedField = nil
                        viewModel.resetModelName()
                    }
                    .buttonStyle(.retro)
                }
                Text(SettingsModelText.help)
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Diagnostics

    private var diagnosticsPage: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
            RetroGroupBox("Performance") {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    Toggle("Show performance overlay", isOn: $viewModel.showsPerformanceOverlay)
                        .toggleStyle(.retroCheckbox)
                    Text(SettingsDiagnosticsText.overlayNote)
                        .font(.retroSmall)
                        .foregroundStyle(RetroColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Copy Performance Report") { copyReport() }
                        .buttonStyle(.retro(.normal, fillsWidth: true))
                }
            }
            RetroGroupBox("Build") {
                Text(SettingsDiagnosticsText.debugNote)
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The report holds span names, counts and durations only (`PerformanceReport`); the
    /// API key is never part of it.
    private func copyReport() {
        let snapshot = PerformanceMonitor.shared.snapshot()
        let scans = scanCounts()
        let counts = PerformanceProbe.itemCounts(snapshot: snapshot, objectScans: scans.objects, roomScans: scans.rooms)
        let context = PerformanceProbe.shared.reportContext(graphicsQuality: viewModel.graphicsQuality, itemCounts: counts)
        let text = PerformanceReport.text(snapshot: snapshot, context: context)
        UIPasteboard.general.string = text
        copyStatus = SettingsDiagnosticsText.copied
        AccessibilityNotification.Announcement(SettingsDiagnosticsText.copied).post()
    }

    // MARK: About

    private var aboutPage: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
            RetroGroupBox("About ScanSpace") {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    RetroValueRow("Version", value: Self.versionString)
                    Text(PrivacyNotes.measurementsAreApproximate)
                        .font(.retroSmall)
                        .foregroundStyle(RetroColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            PrivacyGroup()
            RetroGroupBox("Storage") {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    RetroValueRow("Location", value: "Files › On My iPhone › ScanSpace")
                    Text("Each scan is a folder with a meta.json. Deleting the app deletes all scans — make a backup on the Backup page first.")
                        .font(.retroSmall)
                        .foregroundStyle(RetroColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            RetroGroupBox("Design") {
                NavigationLink {
                    RetroGalleryScreen()
                } label: {
                    Text("Design gallery")
                }
                .buttonStyle(.retro(.normal, fillsWidth: true))
            }
        }
    }

    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    // MARK: Status bar

    private var statusBar: some View {
        RetroStatusBar {
            RetroStatusCell(copyStatus ?? tab.title)
        }
    }
}

#Preview {
    let dependencies = AppDependencies.preview()
    return SettingsScreen(
        viewModel: SettingsViewModel(
            secrets: InMemorySecretStore(),
            settingsStore: InMemorySettingsStore()
        ),
        backup: BackupViewModel(exporter: dependencies.backupExporter, importer: dependencies.backupImporter)
    )
}
