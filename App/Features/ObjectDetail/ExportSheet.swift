import Accessibility
import SwiftUI
import ScanSpaceKit

/// Options and share button for exporting a scan as STL or OBJ for 3D printing.
///
/// Presented as a sheet with its own `NavigationStack`. `onScanUpdated` receives the meta
/// whose file list now includes `exports/`.
struct ExportSheet: View {
    @Bindable var viewModel: ExportViewModel
    let onScanUpdated: @MainActor (ScanMeta) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            Form {
                formatSection
                scaleSection
                flatBaseSection
                sizeSection
                warningSection
                exportSection
            }
            .navigationTitle("Export for 3D printing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    // `interactiveDismissDisabled` only blocks the swipe. Closing mid-export
                    // would skip `onScanUpdated`, leaving the detail screen's file list stale.
                    Button("Done") { dismiss() }
                        .disabled(viewModel.isExporting)
                }
            }
        }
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

    // MARK: Sections

    private var formatSection: some View {
        Section("Format") {
            // Segments get truncated at accessibility text sizes, so use a menu there.
            if dynamicTypeSize.isAccessibilitySize {
                formatPicker.pickerStyle(.menu)
            } else {
                formatPicker.pickerStyle(.segmented)
            }
        }
    }

    private var formatPicker: some View {
        Picker("Format", selection: $viewModel.format) {
            ForEach(MeshExportFormat.allCases) { format in
                Text(format.displayName).tag(format)
            }
        }
        .disabled(viewModel.isExporting)
    }

    /// Locale-aware millimetres, e.g. "12.5 mm" or "12,5 mm".
    private func millimetres(_ value: Double, spelledOut: Bool) -> String {
        let measurement = Measurement(value: value, unit: UnitLength.millimeters)
        let digits = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        return spelledOut
            ? measurement.formatted(.measurement(width: .wide, usage: .asProvided, numberFormatStyle: digits))
            : measurement.formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: digits))
    }

    private var scaleSection: some View {
        Section {
            LabeledContent("Scale") {
                Text("\(Int(viewModel.scalePercent))%").monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(value: $viewModel.scalePercent, in: ExportViewModel.scalePercentRange, step: 5) {
                Text("Scale")
            } minimumValueLabel: {
                Text("\(Int(ExportViewModel.scalePercentRange.lowerBound))%").font(.footnote)
            } maximumValueLabel: {
                Text("\(Int(ExportViewModel.scalePercentRange.upperBound))%").font(.footnote)
            }
            .accessibilityValue("\(Int(viewModel.scalePercent)) percent")
            .disabled(viewModel.isExporting)
        } header: {
            Text("Scale")
        }
    }

    private var flatBaseSection: some View {
        let range = viewModel.flatBaseRange
        let isTooShort = range.upperBound <= range.lowerBound
        return Section {
            Toggle("Flat base", isOn: $viewModel.isFlatBaseEnabled)
                .disabled(viewModel.isExporting || isTooShort)
                .accessibilityHint(isTooShort ? "This model is too short for a flat base." : "")
            if viewModel.isFlatBaseEnabled {
                LabeledContent("Base height") {
                    Text(millimetres(viewModel.flatBaseHeightMillimetres, spelledOut: false)).monospacedDigit()
                }
                .accessibilityHidden(true)
                Slider(value: $viewModel.flatBaseHeightMillimetres, in: range, step: 0.5) {
                    Text("Base height")
                }
                .accessibilityValue(millimetres(viewModel.flatBaseHeightMillimetres, spelledOut: true))
                .disabled(viewModel.isExporting)
            }
        } footer: {
            if isTooShort {
                Text("This model is too short for a flat base.")
            } else {
                Text("Cuts off everything below this height so the print sits flat.")
            }
        }
    }

    private var sizeSection: some View {
        let preview = viewModel.formattedPreview
        return Section("Size") {
            LabeledContent("Printed size (W × D × H)") {
                Text("\(preview.width) × \(preview.depth) × \(preview.height)").monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Printed size")
            .accessibilityValue("Width \(preview.width), depth \(preview.depth), height \(preview.height)")
        }
    }

    /// Only after an export whose flat base could not be closed.
    @ViewBuilder
    private var warningSection: some View {
        if let openBaseWarning = viewModel.openBaseWarning {
            Section {
                Label(openBaseWarning, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
            }
        }
    }

    @ViewBuilder
    private var exportSection: some View {
        Section {
            Button {
                Task { await viewModel.export() }
            } label: {
                HStack {
                    Label("Export", systemImage: "cube")
                    if viewModel.isExporting {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(viewModel.isExporting)
            .accessibilityLabel(viewModel.isExporting ? "Exporting" : "Export")

            switch viewModel.state {
            case .exported(let url, _):
                ShareLink(item: url) {
                    Label("Share \(url.lastPathComponent)", systemImage: "square.and.arrow.up")
                }
            case .failed(let message):
                Label {
                    Text(message).foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                }
            case .idle, .exporting:
                EmptyView()
            }
        } footer: {
            if case .exported = viewModel.state {
                Text("Open in Bambu Handy, save to Files or AirDrop to your Mac. " + ExportViewModel.watertightWarning)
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
