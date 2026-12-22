import Accessibility
import SwiftUI
import UIKit
import ScanSpaceKit
#if canImport(RealityKit) && !targetEnvironment(simulator)
import RealityKit
#endif

/// Full-screen Object Capture flow for one new object scan.
///
/// - `onCompleted` is called once, after the session reported `.completed` and the
///   scan's `meta.files` was synced. The caller then replaces this screen (e.g. with
///   reconstruction). Dropping this view releases the `ObjectCaptureSession`, which
///   Apple requires before a `PhotogrammetrySession` starts.
/// - `onCancelled` is called after the user cancelled (scan deleted) or closed the
///   failure alert (scan deleted or kept, as chosen). A failed scan is only deleted
///   when the user picks "Discard" in that alert; `cancel()` never deletes it.
///
/// In the Simulator, and on devices without LiDAR, it shows an "unsupported" message.
struct ObjectCaptureScreen: View {
    private let store: any ScanStoring
    private let onCompleted: @MainActor (ScanMeta) -> Void
    private let onCancelled: @MainActor () -> Void

    #if canImport(RealityKit) && !targetEnvironment(simulator)
    // NOTE: `State(initialValue:)` keeps only the first instances. Views re-created by
    // a parent build throwaway controllers, which is cheap because the controller
    // creates its `ObjectCaptureSession` lazily.
    @State private var controller: LiveObjectCaptureController
    @State private var viewModel: ObjectCaptureViewModel
    #endif

    /// Guards against reporting completion or cancellation more than once.
    @State private var didReport = false

    init(
        store: any ScanStoring,
        onCompleted: @escaping @MainActor (ScanMeta) -> Void,
        onCancelled: @escaping @MainActor () -> Void
    ) {
        self.store = store
        self.onCompleted = onCompleted
        self.onCancelled = onCancelled
        #if canImport(RealityKit) && !targetEnvironment(simulator)
        let controller = LiveObjectCaptureController()
        _controller = State(initialValue: controller)
        _viewModel = State(initialValue: ObjectCaptureViewModel(controller: controller, store: store))
        #endif
    }

    var body: some View {
        #if canImport(RealityKit) && !targetEnvironment(simulator)
        if ObjectCaptureSession.isSupported {
            CameraAccessGate(onClose: { report { onCancelled() } }) { captureContent }
        } else {
            unsupportedContent
        }
        #else
        unsupportedContent
        #endif
    }

    // MARK: Unsupported

    private var unsupportedContent: some View {
        RetroEmptyState(
            UnsupportedCaptureMessage.title(for: .object),
            message: UnsupportedCaptureMessage.body(for: .object),
            kind: .warning
        ) {
            Button("Close") { report { onCancelled() } }
                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
        }
        .background { RetroColor.desktop.ignoresSafeArea() }
    }

    /// Runs `action` only for the first report (completion, cancel or close).
    private func report(_ action: @MainActor () -> Void) {
        guard !didReport else { return }
        didReport = true
        action()
    }

    #if canImport(RealityKit) && !targetEnvironment(simulator)

    // MARK: Capture

    private var captureContent: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Like Apple's sample, ObjectCaptureView appears right after the session
            // started (the overlay shows "Starting camera…" on top) and is removed once
            // the session finishes; keeping it after `.completed` / `.failed` is not
            // supported.
            if viewModel.isShowingCaptureView {
                ObjectCaptureView(session: controller.session)
                    .ignoresSafeArea()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Live camera view of the object being scanned")
                ObjectCaptureOverlay(viewModel: viewModel)
                    // VoiceOver reaches the guidance and controls before the camera view.
                    .accessibilitySortPriority(1)
            } else {
                statusView
            }
        }
        .accessibilityElement(children: .contain)
        .statusBarHidden()
        .task { viewModel.start() }
        .onChange(of: viewModel.phase) { _, phase in
            switch phase {
            case .finishing:
                // The overlay is gone in this phase, so announce the progress here.
                AccessibilityNotification.Announcement("Saving images").post()
            case .completed(let meta):
                AccessibilityNotification.Announcement("Images saved").post()
                report { onCompleted(meta) }
            case .cancelled:
                report { onCancelled() }
            default:
                break
            }
        }
        .retroMessageBox(
            "Capture failed",
            isPresented: failureAlertBinding,
            kind: .error,
            message: failureMessage,
            actions: failureActions
        )
        .onAppear {
            // Capturing takes minutes without touching the screen.
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            // Dismissed mid-capture (e.g. by the caller): stop the session and clean up
            // like Cancel. No-op while finishing and once completed, failed or
            // cancelled, so a dismissal never deletes a fully captured scan.
            if viewModel.isActive {
                viewModel.cancel()
            }
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch viewModel.phase {
        case .idle, .starting:
            CaptureBusyScreen(caption: "Starting camera…")
        case .finishing:
            VStack(spacing: RetroMetrics.spacing) {
                CaptureBusyScreen(caption: "Saving images…")
                if viewModel.isFinishingOverdue {
                    // The session may never report the end, e.g. after a phone call.
                    CapturePanel {
                        VStack(spacing: RetroMetrics.spacing) {
                            Text("Saving takes longer than usual. The photos taken so far are already saved.")
                                .font(.retroBody)
                                .multilineTextAlignment(.center)
                            Button("Continue With Saved Photos") { viewModel.continueWithSavedPhotos() }
                                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                        }
                    }
                    .padding(RetroMetrics.screenMargin)
                }
            }
        case .completed:
            CaptureBusyScreen(caption: "Images saved")
        default:
            EmptyView()
        }
    }

    private var failureMessage: String {
        if viewModel.canKeepFailedScan {
            viewModel.instruction
                + "\n\nKeep the images to try building a model later. Discard deletes all photos of this scan."
        } else {
            viewModel.instruction
        }
    }

    private var failureActions: [RetroMessageBoxAction] {
        if viewModel.canKeepFailedScan {
            [
                RetroMessageBoxAction("Discard", role: .destructive) {
                    viewModel.discardFailedScan()
                    report { onCancelled() }
                },
                RetroMessageBoxAction("Keep Images", role: .cancel) {
                    report { onCancelled() }
                },
            ]
        } else {
            [RetroMessageBoxAction("Close", role: .cancel) { report { onCancelled() } }]
        }
    }

    /// The setter is a no-op: the message box buttons report and leave the screen themselves
    /// (see `ScanListScreen.renameBinding` for why).
    private var failureAlertBinding: Binding<Bool> {
        Binding(
            get: {
                if case .failed = viewModel.phase { return !didReport }
                return false
            },
            set: { _ in }
        )
    }
    #endif
}

#Preview("Unsupported (Simulator)") {
    ObjectCaptureScreen(
        store: AppDependencies.preview().scanStore,
        onCompleted: { _ in },
        onCancelled: {}
    )
}
