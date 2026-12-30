import Accessibility
import SwiftUI
import ScanSpaceKit

/// Options and share button for exporting a scan as STL or OBJ for 3D printing.
///
/// Presented as a sheet: a retro window with a title bar. `onScanUpdated` receives the meta
/// whose file list now includes `exports/`.
struct ExportSheet: View {
    @Bindable var viewModel: ExportViewModel
    let onScanUpdated: @MainActor (ScanMeta) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Closing mid-export would skip `onScanUpdated`, leaving the detail screen's file
            // list stale, so Done and the close button wait for the export to end.
            RetroTitleBar(title: "Export for 3D Printing", onClose: viewModel.isExporting ? nil : { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    // The tab strip sits on its page; the options are the page.
                    VStack(spacing: 0) {
                        ExportFormatTabs(viewModel: viewModel)
                        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                            ExportScaleGroup(viewModel: viewModel)
                            ExportFlatBaseGroup(viewModel: viewModel)
                            ExportSizeGroup(viewModel: viewModel)
                        }
                        .retroTabPage()
                    }
                    ExportWarning(viewModel: viewModel)
                    ExportActionGroup(viewModel: viewModel)
                    TrailingButtonRow {
                        Button("Done") { dismiss() }
                            .buttonStyle(.retro)
                            .disabled(viewModel.isExporting)
                    }
                }
                .padding(RetroMetrics.windowPadding)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(RetroColor.face)
        .retroSheet()
        .interactiveDismissDisabled(viewModel.isExporting)
        .onDisappear { viewModel.cancelExport() }
        .onChange(of: viewModel.updatedScan) { _, meta in
            if let meta { onScanUpdated(meta) }
        }
        .onChange(of: viewModel.state) { _, state in
            switch state {
            case .exported:
                let warning = viewModel.openBaseWarning.map { " " + $0 } ?? ""
                AccessibilityNotification.Announcement("Export finished." + warning).post()
            case .failed(let message):
                AccessibilityNotification.Announcement(message).post()
            case .idle, .exporting:
                break
            }
        }
    }
}

// MARK: Groups

/// Format choice as tabs; the options below are the tab's page.
private struct ExportFormatTabs: View {
    @Bindable var viewModel: ExportViewModel

    var body: some View {
        RetroTabStrip(
            "Format",
            selection: $viewModel.format,
            tabs: MeshExportFormat.allCases.map { RetroTabItem($0.displayName, value: $0) }
        )
        .disabled(viewModel.isExporting)
    }
}

private struct ExportScaleGroup: View {
    @Bindable var viewModel: ExportViewModel

    var body: some View {
        let range = ExportViewModel.scalePercentRange
        RetroGroupBox("Scale") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                Text("\(Int(viewModel.scalePercent))%")
                    .font(.retroMono)
                    .accessibilityHidden(true)
                HStack(spacing: RetroMetrics.spacing) {
                    Text("\(Int(range.lowerBound))%").font(.retroSmall)
                    RetroSlider(value: $viewModel.scalePercent, in: range, step: 5)
                        .accessibilityLabel("Scale")
                        .accessibilityValue("\(Int(viewModel.scalePercent)) percent")
                        .disabled(viewModel.isExporting)
                    Text("\(Int(range.upperBound))%").font(.retroSmall)
                }
            }
        }
    }
}

private struct ExportFlatBaseGroup: View {
    @Bindable var viewModel: ExportViewModel

    var body: some View {
        let range = viewModel.flatBaseRange
        let isTooShort = range.upperBound <= range.lowerBound
        RetroGroupBox("Flat base") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
                Toggle("Flat base", isOn: $viewModel.isFlatBaseEnabled)
                    .toggleStyle(.retroCheckbox)
                    .disabled(viewModel.isExporting || isTooShort)
                    .accessibilityHint(isTooShort ? "This model is too short for a flat base." : "")
                if viewModel.isFlatBaseEnabled {
                    Text("Base height: " + Self.millimetres(viewModel.flatBaseHeightMillimetres, spelledOut: false))
                        .font(.retroMono)
                        .accessibilityHidden(true)
                    RetroSlider(value: $viewModel.flatBaseHeightMillimetres, in: range, step: 0.5)
                        .accessibilityLabel("Base height")
                        .accessibilityValue(Self.millimetres(viewModel.flatBaseHeightMillimetres, spelledOut: true))
                        .disabled(viewModel.isExporting)
                }
                Text(
                    isTooShort
                        ? "This model is too short for a flat base."
                        : "Cuts off everything below this height so the print sits flat."
                )
                .font(.retroSmall)
            }
        }
    }

    /// Locale-aware millimetres, e.g. "12.5 mm" or "12,5 mm".
    static func millimetres(_ value: Double, spelledOut: Bool) -> String {
        let measurement = Measurement(value: value, unit: UnitLength.millimeters)
        let digits = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        return spelledOut
            ? measurement.formatted(.measurement(width: .wide, usage: .asProvided, numberFormatStyle: digits))
            : measurement.formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: digits))
    }
}

private struct ExportSizeGroup: View {
    let viewModel: ExportViewModel

    var body: some View {
        let preview = viewModel.formattedPreview
        RetroGroupBox("Size") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacingTight) {
                Text("Printed size (W × D × H)")
                    .font(.retroSmall)
                Text("\(preview.width) × \(preview.depth) × \(preview.height)")
                    .font(.retroMono)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Printed size")
            .accessibilityValue("Width \(preview.width), depth \(preview.depth), height \(preview.height)")
        }
    }
}

/// Only after an export whose flat base could not be closed.
private struct ExportWarning: View {
    let viewModel: ExportViewModel

    var body: some View {
        if let openBaseWarning = viewModel.openBaseWarning {
            HStack(alignment: .top, spacing: RetroMetrics.spacingLarge) {
                RetroMessageIcon(kind: .warning)
                Text(openBaseWarning)
                    .font(.retroSmall)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }
}

private struct ExportActionGroup: View {
    let viewModel: ExportViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            Button {
                Task { await viewModel.export() }
            } label: {
                Label("Export", systemImage: "cube")
            }
            .buttonStyle(.retro(.defaultAction, fillsWidth: true))
            .disabled(viewModel.isExporting)
            .accessibilityLabel(viewModel.isExporting ? "Exporting" : "Export")

            if viewModel.isExporting {
                ProgressView()
                    .progressViewStyle(.retro)
                    .accessibilityLabel("Exporting")
            }

            switch viewModel.state {
            case .exported(let url, _):
                ShareLink(item: url) {
                    Label("Share \(url.lastPathComponent)", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.retro(.normal, fillsWidth: true))
                Text("Open in Bambu Handy, save to Files or AirDrop to your Mac. " + ExportViewModel.watertightWarning)
                    .font(.retroSmall)
            case .failed(let message):
                HStack(alignment: .top, spacing: RetroMetrics.spacingLarge) {
                    RetroMessageIcon(kind: .error)
                    Text(message)
                        .font(.retroBody)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            case .idle, .exporting:
                EmptyView()
            }
        }
    }
}

#Preview("Export sheet") {
    let scan = ScanMeta(id: UUID(), kind: .object, name: "Coffee mug", createdAt: .now)
    ExportSheet(
        viewModel: ExportViewModel(
            scan: scan,
            mesh: .cube(edge: 0.08),
            store: AppDependencies.preview().scanStore,
            exporter: MeshExporter(),
            lengthUnit: .cm
        ),
        onScanUpdated: { _ in }
    )
}
