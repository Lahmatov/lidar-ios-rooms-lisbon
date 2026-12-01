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
                    if viewModel.isBusy {
                        Button("Cancel") { close() }
                    } else {
                        Button("Close") { close() }
                    }
                }
            }
        }
        // Swiping the sheet away would silently throw away minutes of work.
        .interactiveDismissDisabled(viewModel.isBusy)
        .onChange(of: viewModel.phase) { _, phase in
            if case .completed(let meta) = phase {
                report { onCompleted(meta) }
            }
        }
        .onChange(of: viewModel.isBusy, initial: true) { _, isBusy in
            // Reconstruction takes minutes; auto-lock would suspend the app and stop it.
            UIApplication.shared.isIdleTimerDisabled = isBusy
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            // Dismissed by the caller mid-run: stop the session like Cancel.
            if viewModel.isBusy {
                viewModel.cancel()
            }
        }
    }

    // MARK: Form

    private var reconstructionForm: some View {
        Form {
            Section {
                Picker("Detail", selection: $viewModel.detail) {
                    ForEach(ReconstructionDetail.allCases) { detail in
                        Text(detail.displayName).tag(detail)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!viewModel.canChangeDetail)
            } header: {
                Text("Detail")
            } footer: {
                Text(viewModel.detail.summary)
            }

            statusSection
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
                Button("Cancel") { close() }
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
                Label(viewModel.statusTitle, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }

        case .failed(let message):
            Section {
                Text(message)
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
        if viewModel.isBusy {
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
