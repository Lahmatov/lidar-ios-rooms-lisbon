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
    @Environment(\.scenePhase) private var scenePhase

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
                    ReconstructionContent(viewModel: viewModel, onClose: close)
                } else {
                    unsupportedContent
                }
            }
            .retroScreen(.face)
            .navigationTitle(viewModel.scan.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if viewModel.canCancel {
                        RetroBarButton("Cancel") { isConfirmingCancel = true }
                    } else if viewModel.isBusy {
                        // `.finalizing`: the model is already saved and the scan is being
                        // updated. Stopping now would leave the scan's file list stale.
                        RetroBarButton("Cancel") {}
                            .disabled(true)
                            .accessibilityHint("The model is being saved and can't be stopped now.")
                    } else {
                        RetroBarButton("Close") { close() }
                    }
                }
            }
            .retroMessageBox(
                "Stop creating the 3D model?",
                isPresented: $isConfirmingCancel,
                kind: .question,
                message: "Your photos are kept, so you can try again later.",
                actions: [
                    RetroMessageBoxAction("Stop", role: .destructive) {
                        // The run may have moved on to saving while the dialog was open.
                        if viewModel.canCancel {
                            close()
                        }
                    },
                    RetroMessageBoxAction("Keep Going", role: .cancel),
                ]
            )
        }
        // White tint for the bar's own controls (Phase 7.1).
        .retroNavigationContainer()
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
        .onChange(of: scenePhase) { _, newPhase in
            // iOS stops GPU work in the background, which can end the session with an error.
            switch newPhase {
            case .background: viewModel.appDidEnterBackground()
            case .active: viewModel.appDidBecomeActive()
            default: break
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

    /// Detail levels that on-device PhotogrammetrySession supports on iPhone.
    /// `.medium` exists only in the macOS SDK.
    static let availableDetails: [ReconstructionDetail] = [.reduced]

    /// Why only Reduced is offered (see docs/scanning-limits.md).
    static let detailLimitNote =
        "iPhone builds models at Reduced detail only. Your photos stay in the scan's Images folder for a higher-detail rebuild on a Mac."

    // MARK: Unsupported

    private var unsupportedContent: some View {
        RetroEmptyState(
            "Can't create a 3D model here",
            message: ReconstructionViewModel.unsupportedMessage,
            kind: .warning
        ) {
            Button("Close") { close() }
                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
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

// MARK: Content

/// The options and the status of the run. The status part is its own view, so the throttled
/// progress updates re-evaluate only that part and not the options or the navigation chrome.
private struct ReconstructionContent: View {
    @Bindable var viewModel: ReconstructionViewModel
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                ReconstructionOptions(viewModel: viewModel)
                ReconstructionStatus(viewModel: viewModel, onClose: onClose)
            }
            .padding(RetroMetrics.windowPadding)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct ReconstructionOptions: View {
    @Bindable var viewModel: ReconstructionViewModel

    var body: some View {
        RetroGroupBox("Detail") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                detailChoice
                    .disabled(!viewModel.canChangeDetail)
                RetroHint(viewModel.detail.summary + " " + ReconstructionScreen.detailLimitNote)
            }
        }
        RetroGroupBox("Texture") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                Toggle("Low-texture object", isOn: $viewModel.isLowTextureObject)
                    .toggleStyle(.retroCheckbox)
                    .disabled(!viewModel.canChangeDetail)
                Text("Turn on for plain, smooth or single-colour objects. Finds more matching points, but takes longer.")
                    .font(.retroSmall)
            }
        }
    }

    /// A plain row when only one level is available; otherwise radio buttons (they wrap at
    /// accessibility text sizes where segment titles would be truncated).
    @ViewBuilder
    private var detailChoice: some View {
        if ReconstructionScreen.availableDetails.count <= 1 {
            HStack {
                Text("Detail")
                    .font(.retroBody)
                Spacer(minLength: RetroMetrics.spacing)
                Text(viewModel.detail.displayName)
                    .font(.retroBody)
                    .retroInsetPanel(padding: RetroMetrics.spacingSmall)
            }
            .accessibilityElement(children: .combine)
        } else {
            RetroRadioGroup(
                "Detail",
                selection: $viewModel.detail,
                options: ReconstructionScreen.availableDetails.map { RetroRadioOption($0.displayName, value: $0) }
            )
        }
    }
}

private struct ReconstructionStatus: View {
    let viewModel: ReconstructionViewModel
    let onClose: () -> Void

    var body: some View {
        switch viewModel.phase {
        case .idle, .cancelled:
            startBlock
        case .running(let fraction, _):
            runningBlock(fraction: fraction)
        case .finalizing:
            RetroWindow(viewModel.statusTitle) {
                ProgressView()
                    .progressViewStyle(.retro)
                    .accessibilityLabel(viewModel.statusTitle)
            }
            keepOpenHint
        case .completed:
            completedBlock
        case .failed(let message):
            failedBlock(message: message)
        }
    }

    private var keepOpenHint: some View {
        Text(ReconstructionViewModel.keepOpenHint)
            .font(.retroSmall)
            .foregroundStyle(RetroColor.text)
    }

    private var startBlock: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            if viewModel.phase == .cancelled {
                Text(viewModel.statusTitle)
                    .font(.retroCaption)
                    .foregroundStyle(RetroColor.text)
                    .accessibilityAddTraits(.isHeader)
            }
            Button {
                viewModel.start()
            } label: {
                Label("Create 3D Model", systemImage: "cube")
            }
            .buttonStyle(.retro(.defaultAction, fillsWidth: true))
            .disabled(!viewModel.canStart)
            Text("Takes a few minutes and runs entirely on your iPhone. " + ReconstructionViewModel.keepOpenHint)
                .font(.retroSmall)
                .foregroundStyle(RetroColor.text)
        }
    }

    /// The progress bar reads the view model's throttled fraction (4 Hz at most).
    private func runningBlock(fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            RetroWindow(viewModel.statusTitle) {
                ProgressView(value: fraction)
                    .progressViewStyle(.retro)
                    .accessibilityLabel(viewModel.statusTitle)
                    .accessibilityValue(viewModel.progressText)
            }
            RetroStatusBar {
                if let stageText = viewModel.stageText {
                    RetroStatusCell("Step: " + stageText)
                }
                RetroStatusCell(viewModel.progressText, expands: false)
            }
            unusablePhotosRow
            keepOpenHint
        }
    }

    private var completedBlock: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            // The check mark's shape and the text carry the state, not colour.
            Label(viewModel.statusTitle, systemImage: "checkmark.circle.fill")
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
            unusablePhotosRow
        }
    }

    private func failedBlock(message: String) -> some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            Text(viewModel.statusTitle)
                .font(.retroCaption)
                .foregroundStyle(RetroColor.text)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: RetroMetrics.spacingLarge) {
                RetroMessageIcon(kind: .error)
                Text(message)
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Button("Try Again") { viewModel.start() }
                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                .disabled(!viewModel.canStart)
            Button("Close") { onClose() }
                .buttonStyle(.retro(.normal, fillsWidth: true))
            Text(
                viewModel.detail == .medium
                    ? "Your photos are kept. Reduced detail needs less memory and often works when Medium fails."
                    : "Your photos are kept, so you can try again."
            )
            .font(.retroSmall)
            .foregroundStyle(RetroColor.text)
        }
    }

    /// "N photos could not be used" (blurry, dark or not matching the others).
    @ViewBuilder
    private var unusablePhotosRow: some View {
        if let text = viewModel.unusablePhotosText {
            Label(text, systemImage: "exclamationmark.triangle")
                .font(.retroSmall)
                .foregroundStyle(RetroColor.text)
        }
    }
}
