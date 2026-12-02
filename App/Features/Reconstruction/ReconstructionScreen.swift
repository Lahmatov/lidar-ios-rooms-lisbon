import Accessibility
import SwiftUI
import UIKit
import ScanSpaceKit

/// Builds `model.usdz` (and `thumbnail.jpg`) from a captured object scan on the device.
///
/// - `onCompleted` is called once, with the meta returned by `syncFileList` after the
///   model was written. The caller then replaces or dismisses this screen.
/// - `onCancelled` is called after the user cancelled a run (images are kept) or
///   closed the screen.
///
/// Presented modally with its own `NavigationStack`. In the Simulator and on devices
/// without photogrammetry support it shows the `ReconstructionError.notSupported` text.
struct ReconstructionScreen: View {
    private let onCompleted: @MainActor (ScanMeta) -> Void
    private let onCancelled: @MainActor () -> Void

    // NOTE: `State(initialValue:)` keeps only the first instance; view models built for
    // re-created view structs are cheap and never started.
    @State private var viewModel: ReconstructionViewModel
    /// Guards against reporting completion or cancellation more than once.
    @State private var didReport = false
    /// Cancelling throws away minutes of work, so it is confirmed first.
    @State private var isConfirmingCancel = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        scan: ScanMeta,
        store: any ScanStoring,
        onCompleted: @escaping @MainActor (ScanMeta) -> Void,
        onCancelled: @escaping @MainActor () -> Void
    ) {
        self.onCompleted = onCompleted
        self.onCancelled = onCancelled
        _viewModel = State(initialValue: ReconstructionViewModel(
            scan: scan,
            store: store,
            reconstructor: Self.makeReconstructor(),
            thumbnails: ImageIOThumbnailGenerator()
        ))
    }

    private static func makeReconstructor() -> any PhotogrammetryReconstructing {
        #if canImport(RealityKit) && !targetEnvironment(simulator)
        return LivePhotogrammetryReconstructor()
        #else
        return UnsupportedReconstructor()
        #endif
    }

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isSupported {
                    reconstructionForm
                } else {
                    unsupportedContent
                }
            }
            .navigationTitle(viewModel.scan.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if viewModel.canCancel {
                        Button("Cancel") { isConfirmingCancel = true }
                    } else if viewModel.isBusy {
                        // `.finalizing`: the model is already saved and the scan is being
                        // updated. Stopping now would leave the scan's file list stale.
                        Button("Cancel") {}
                            .disabled(true)
                            .accessibilityHint("The model is being saved and can't be stopped now.")
                    } else {
                        Button("Close") { close() }
                    }
                }
            }
            .confirmationDialog(
                "Stop creating the 3D model?",
                isPresented: $isConfirmingCancel,
                titleVisibility: .visible
            ) {
                Button("Stop", role: .destructive) {
                    // The run may have moved on to saving while the dialog was open.
                    if viewModel.canCancel {
                        close()
                    }
                }
                Button("Keep going", role: .cancel) {}
            } message: {
                Text("Your photos are kept, so you can try again later.")
            }
        }
        // Swiping the sheet away would silently throw away minutes of work.
        .interactiveDismissDisabled(viewModel.isBusy)
        .onChange(of: viewModel.phase) { oldPhase, phase in
            if let announcement = ReconstructionViewModel.accessibilityAnnouncement(from: oldPhase, to: phase) {
                AccessibilityNotification.Announcement(announcement).post()
            }
            if case .completed(let meta) = phase {
                report { onCompleted(meta) }
            }
        }
        .onChange(of: viewModel.stage) { oldStage, stage in
            // Only stage changes are announced; percentages would be too chatty.
            if let announcement = ReconstructionViewModel.accessibilityAnnouncement(fromStage: oldStage, to: stage) {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
        .onChange(of: viewModel.canCancel) { _, canCancel in
            // Nothing left to confirm once the run is saving, finished or failed.
            if !canCancel {
                isConfirmingCancel = false
            }
        }
        .onChange(of: viewModel.isBusy, initial: true) { _, isBusy in
            // Reconstruction takes minutes; auto-lock would suspend the app and stop it.
            UIApplication.shared.isIdleTimerDisabled = isBusy
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            // Dismissed by the caller mid-run: stop the session like Cancel. A run that
            // is already saving (`.finalizing`) finishes on its own.
            if viewModel.canCancel {
                viewModel.cancel()
            }
        }
    }

    // MARK: Form

    private var reconstructionForm: some View {
        Form {
            Section {
                detailPicker
                    .disabled(!viewModel.canChangeDetail)
            } header: {
                Text("Detail")
            } footer: {
                Text(viewModel.detail.summary + " " + Self.detailLimitNote)
            }

            Section {
                Toggle("Low-texture object", isOn: $viewModel.isLowTextureObject)
                    .disabled(!viewModel.canChangeDetail)
            } footer: {
                Text("Turn on for plain, smooth or single-colour objects. Finds more matching points, but takes longer.")
            }

            statusSection
        }
    }

    /// Detail levels that on-device PhotogrammetrySession supports on iPhone.
    /// `.medium` exists only in the macOS SDK.
    static let availableDetails: [ReconstructionDetail] = [.reduced]

    /// Why only Reduced is offered (see docs/scanning-limits.md).
    static let detailLimitNote =
        "iPhone builds models at Reduced detail only. Your photos stay in the scan's Images folder for a higher-detail rebuild on a Mac."

    /// A plain row when only one level is available; otherwise a segmented control,
    /// or a menu at accessibility text sizes where segment titles would be truncated.
    @ViewBuilder
    private var detailPicker: some View {
        let picker = Picker("Detail", selection: $viewModel.detail) {
            ForEach(Self.availableDetails) { detail in
                Text(detail.displayName).tag(detail)
            }
        }
        if Self.availableDetails.count <= 1 {
            LabeledContent("Detail", value: viewModel.detail.displayName)
        } else if dynamicTypeSize.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        switch viewModel.phase {
        case .idle, .cancelled:
            Section {
                Button {
                    viewModel.start()
                } label: {
                    Label("Create 3D model", systemImage: "cube")
                }
                .disabled(!viewModel.canStart)
            } header: {
                if viewModel.phase == .cancelled {
                    Text(viewModel.statusTitle)
                }
            } footer: {
                Text("Takes a few minutes and runs entirely on your iPhone. " + ReconstructionViewModel.keepOpenHint)
            }

        case .running(let fraction, _):
            Section {
                ProgressView(value: fraction) {
                    Text(viewModel.statusTitle)
                } currentValueLabel: {
                    Text(viewModel.progressText)
                        .monospacedDigit()
                }
                if let stageText = viewModel.stageText {
                    LabeledContent("Step", value: stageText)
                }
                unusablePhotosRow
            } footer: {
                Text(ReconstructionViewModel.keepOpenHint)
            }

        case .finalizing:
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(viewModel.statusTitle)
                }
            } footer: {
                Text(ReconstructionViewModel.keepOpenHint)
            }

        case .completed:
            Section {
                // Colour only on the icon: green text has too little contrast to read.
                Label {
                    Text(viewModel.statusTitle)
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                unusablePhotosRow
            }

        case .failed(let message):
            Section {
                Label {
                    Text(message)
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
                Button("Try again") { viewModel.start() }
                    .disabled(!viewModel.canStart)
                Button("Close") { close() }
            } header: {
                Text(viewModel.statusTitle)
            } footer: {
                if viewModel.detail == .medium {
                    Text("Your photos are kept. Reduced detail needs less memory and often works when Medium fails.")
                } else {
                    Text("Your photos are kept, so you can try again.")
                }
            }
        }
    }

    /// "N photos could not be used" (blurry, dark or not matching the others).
    @ViewBuilder
    private var unusablePhotosRow: some View {
        if let text = viewModel.unusablePhotosText {
            Label {
                Text(text)
                    .foregroundStyle(.primary)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            .font(.subheadline)
        }
    }

    // MARK: Unsupported

    private var unsupportedContent: some View {
        ContentUnavailableView {
            Label("Can't create a 3D model here", systemImage: "cube.transparent")
        } description: {
            Text(ReconstructionViewModel.unsupportedMessage)
        } actions: {
            Button("Close") { close() }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: Actions

    /// Cancel a running reconstruction (images are kept) and leave the screen.
    private func close() {
        if viewModel.canCancel {
            viewModel.cancel()
        }
        report { onCancelled() }
    }

    /// Runs `action` only for the first report (completion, cancel or close).
    private func report(_ action: @MainActor () -> Void) {
        guard !didReport else { return }
        didReport = true
        action()
    }
}

#Preview("Unsupported (Simulator)") {
    ReconstructionScreen(
        scan: ScanMeta(id: UUID(), kind: .object, name: "Coffee mug", createdAt: .now),
        store: AppDependencies.preview().scanStore,
        onCompleted: { _ in },
        onCancelled: {}
    )
}
