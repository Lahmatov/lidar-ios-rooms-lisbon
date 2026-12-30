import Accessibility
import SwiftUI
import ScanSpaceKit

/// The export buttons of the estimate screen (Phase 8): the estimate as CSV and as PDF
/// through the share sheet. Owns its export view model and its temporary files.
struct EstimateExportSection: View {
    private let input: EstimateExportInput
    @State private var viewModel: EstimateExportViewModel

    /// - Parameter input: a snapshot of what is exported. The section notices a new value
    ///   and drops files made from an older one.
    init(input: EstimateExportInput) {
        self.input = input
        _viewModel = State(initialValue: EstimateExportViewModel(input: input, renderer: EstimatePDFRenderer()))
    }

    var body: some View {
        RetroGroupBox("Export") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                ForEach(EstimateExportViewModel.Format.allCases) { format in
                    EstimateExportRow(viewModel: viewModel, format: format)
                }
                if let busyFormat = viewModel.busyFormat {
                    ProgressView("Making the \(busyFormat.displayName) file…")
                        .progressViewStyle(.retro)
                }
                Text("CSV opens in a spreadsheet. PDF has the estimate, the measurements and a plan to scale.")
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // The state keeps the view model of the first input, so later ones are handed over.
        .onChange(of: input, initial: true) { _, newInput in viewModel.update(input: newInput) }
        .onDisappear { viewModel.cancel() }
        .onChange(of: viewModel.fileURLs) { oldURLs, newURLs in announce(from: oldURLs, to: newURLs) }
        .retroMessageBox(
            "Export failed",
            isPresented: isShowingError,
            kind: .error,
            message: viewModel.errorText,
            actions: [RetroMessageBoxAction("OK", role: .defaultAction)]
        )
    }

    private var isShowingError: Binding<Bool> {
        let viewModel = self.viewModel
        return Binding(
            get: { viewModel.errorText != nil },
            set: { isShown in
                if !isShown { viewModel.dismissError() }
            }
        )
    }

    /// Tells VoiceOver users that a file is ready; removed files are not announced.
    private func announce(
        from oldURLs: [EstimateExportViewModel.Format: URL],
        to newURLs: [EstimateExportViewModel.Format: URL]
    ) {
        for format in EstimateExportViewModel.Format.allCases {
            guard let url = newURLs[format], url != oldURLs[format] else { continue }
            AccessibilityNotification.Announcement("\(format.displayName) file is ready to share.").post()
        }
    }
}

/// One format: the button that makes the file and, once there is one, the share button.
private struct EstimateExportRow: View {
    let viewModel: EstimateExportViewModel
    let format: EstimateExportViewModel.Format

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Button("Export \(format.displayName)") {
                let viewModel = self.viewModel
                let format = self.format
                Task { await viewModel.export(format) }
            }
            .buttonStyle(.retro(.normal, fillsWidth: true))
            .disabled(viewModel.isBusy)
            .accessibilityLabel(exportLabel)

            if let url = viewModel.url(for: format) {
                ShareLink(item: url) {
                    Label("Share \(format.displayName)", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.retro(.normal, fillsWidth: true))
                .accessibilityLabel("Share \(format.displayName) file")
            }
        }
    }

    private var exportLabel: String {
        viewModel.busyFormat == format
            ? "Exporting \(format.displayName)"
            : "Export \(format.displayName) file of the estimate"
    }
}

#Preview("Estimate export") {
    ScrollView {
        EstimateExportSection(input: EstimateExportInput(
            scanName: "Sample apartment",
            plan: .empty,
            report: .empty,
            bill: .empty,
            lengthUnit: .cm
        ))
        .padding(RetroMetrics.screenMargin)
    }
    .background(RetroColor.face)
}
