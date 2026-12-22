import Accessibility
import SwiftUI
import UIKit
import ScanSpaceKit
#if canImport(RoomPlan) && !targetEnvironment(simulator)
import RoomPlan
#endif

/// Full-screen RoomPlan flow for one new room scan: scan a room, then "Add another room"
/// or "Finish" (merge, export and save).
///
/// `onFinished` is called exactly once: with the saved scan, or with `nil` when the user
/// cancelled or closed the screen without saving (nothing is left on disk then).
///
/// In the Simulator, and on devices without LiDAR, it shows the "unsupported" message.
struct RoomCaptureScreen: View {
    private let store: any ScanStoring
    private let floorPlanStore: any FloorPlanStoring
    private let onFinished: @MainActor (ScanMeta?) -> Void

    #if canImport(RoomPlan) && !targetEnvironment(simulator)
    // NOTE: `State(initialValue:)` keeps only the first instances. Views re-created by
    // a parent build throwaway controllers, which is cheap because the controller
    // creates its `RoomCaptureView` lazily.
    @State private var controller: LiveRoomCaptureController
    @State private var viewModel: RoomCaptureViewModel
    /// Keeps the app running while the rooms are merged, exported and saved.
    @State private var backgroundTime = BackgroundTimeHolder()
    #endif

    /// Guards against reporting more than once.
    @State private var didReport = false
    /// Going to the background pauses the room in progress (see `.interrupted`).
    @Environment(\.scenePhase) private var scenePhase

    init(
        store: any ScanStoring,
        floorPlanStore: any FloorPlanStoring,
        onFinished: @escaping @MainActor (ScanMeta?) -> Void
    ) {
        self.store = store
        self.floorPlanStore = floorPlanStore
        self.onFinished = onFinished
        #if canImport(RoomPlan) && !targetEnvironment(simulator)
        let controller = LiveRoomCaptureController()
        _controller = State(initialValue: controller)
        _viewModel = State(initialValue: RoomCaptureViewModel(
            controller: controller,
            store: store,
            floorPlanStore: floorPlanStore
        ))
        #endif
    }

    var body: some View {
        #if canImport(RoomPlan) && !targetEnvironment(simulator)
        if RoomCaptureSession.isSupported {
            CameraAccessGate(onClose: { report(nil) }) { captureContent }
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
            UnsupportedCaptureMessage.title(for: .room),
            message: UnsupportedCaptureMessage.body(for: .room),
            kind: .warning
        ) {
            Button("Close") { report(nil) }
                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
        }
        .background { RetroColor.desktop.ignoresSafeArea() }
    }

    /// Calls `onFinished` only for the first report (saved, cancelled or closed).
    private func report(_ meta: ScanMeta?) {
        guard !didReport else { return }
        didReport = true
        onFinished(meta)
    }

    #if canImport(RoomPlan) && !targetEnvironment(simulator)

    // MARK: Capture

    private var captureContent: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // The same `RoomCaptureView` (owned by the controller) is shown for every room
            // and stays on screen behind the "room captured" / "room failed" prompts.
            if viewModel.isShowingCaptureView {
                RoomCaptureViewContainer(controller: controller)
                    .ignoresSafeArea()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Live camera view of the room being scanned")
                RoomCaptureOverlay(viewModel: viewModel)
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
            if phase == .merging {
                backgroundTime.begin("Save room scan")
            } else {
                backgroundTime.end()
            }
            switch phase {
            case .merging:
                // The overlay is gone in this phase, so announce the progress here.
                AccessibilityNotification.Announcement(viewModel.instruction).post()
            case .saved(let meta):
                AccessibilityNotification.Announcement("Room scan saved").post()
                report(meta)
            case .cancelled:
                report(nil)
            default:
                break
            }
        }
        .retroMessageBox(
            failureTitle,
            isPresented: failureAlertBinding,
            kind: .error,
            message: failureMessage,
            actions: failureActions
        )
        .onChange(of: scenePhase) { _, newPhase in
            // The system stops the camera in the background. The AR session keeps its
            // world map, so the room can continue once the user is back and points at
            // a part already scanned. `.inactive` (Control Center, a call banner) is
            // ignored: the camera keeps running there.
            if newPhase == .background {
                controller.appDidEnterBackground()
            }
        }
        .onAppear {
            // Scanning takes minutes without touching the screen.
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            // Dismissed mid-scan (e.g. by the caller): stop the session like Cancel.
            // This also deletes the draft of the rooms so far. A save that is already merging
            // is not interrupted (`cancel()` ignores it) and still ends in the Rooms list.
            if viewModel.isActive {
                viewModel.cancel()
            }
            if viewModel.phase == .cancelled {
                report(nil)
            }
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch viewModel.phase {
        case .idle, .merging:
            CaptureBusyScreen(caption: viewModel.instruction)
        case .saved:
            CapturePanel {
                Label(viewModel.instruction, systemImage: "checkmark.circle.fill")
                    .font(.retroBody)
            }
            .padding(RetroMetrics.screenMargin)
        default:
            EmptyView()
        }
    }

    private var failureMessage: String {
        guard viewModel.canFinish else { return viewModel.instruction }
        let hint = viewModel.canKeepUnmergedRooms
            ? "Keep Rooms saves the rooms as they were scanned, without merging them."
            : "The scanned rooms are kept until you discard them."
        return viewModel.instruction + "\n\n" + hint
    }

    private var failureActions: [RetroMessageBoxAction] {
        guard viewModel.canFinish else {
            return [RetroMessageBoxAction("Close", role: .cancel) { viewModel.cancel() }]
        }
        var actions = [RetroMessageBoxAction("Try Again", role: .defaultAction) { viewModel.finish() }]
        if viewModel.canKeepUnmergedRooms {
            actions.append(RetroMessageBoxAction("Keep Rooms") { viewModel.keepUnmergedRooms() })
        }
        actions.append(RetroMessageBoxAction("Discard", role: .destructive) { viewModel.cancel() })
        return actions
    }

    private var failureTitle: String {
        viewModel.canFinish ? "Couldn't save the scan" : "Room scanning failed"
    }

    /// The setter is a no-op: the message box buttons change the phase themselves, which hides
    /// the box (see `ScanListScreen.renameBinding` for why).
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
    RoomCaptureScreen(
        store: AppDependencies.preview().scanStore,
        floorPlanStore: FloorPlanFileStore(),
        onFinished: { _ in }
    )
}
