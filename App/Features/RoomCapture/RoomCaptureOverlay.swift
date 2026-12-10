import Accessibility
import SwiftUI
import ScanSpaceKit

/// Controls drawn on top of the RoomPlan camera view. Uses only the Kit view model, so it
/// compiles (and previews) without RoomPlan.
///
/// Shown while `viewModel.isShowingCaptureView`: scanning (with RoomPlan's live
/// instruction at the top, the counts found so far and tips before the first wall),
/// paused, processing, "room captured" and "room failed". Merging, saving and the
/// failure message box belong to `RoomCaptureScreen`.
///
/// Phase 7: no state changes per camera frame (counts and instructions come from the view
/// model's throttled properties), every part is a small view that reads only what it shows,
/// panels are opaque (grey with black text, tooltip yellow for the instruction) and nothing
/// animates.
struct RoomCaptureOverlay: View {
    let viewModel: RoomCaptureViewModel

    @State private var confirmingCancel = false

    var body: some View {
        VStack(spacing: 0) {
            RoomCaptureTopBar(viewModel: viewModel, confirmingCancel: $confirmingCancel)
            RoomCaptureInstructionBanner(viewModel: viewModel)
            Spacer(minLength: RetroMetrics.spacingLarge)
            CaptureBottomPanel {
                RoomCapturePanelContent(viewModel: viewModel)
            }
        }
        // Inside the safe area: clear of the Dynamic Island and the home indicator.
        .padding(RetroMetrics.screenMargin)
        .background { RoomCaptureAnnouncer(viewModel: viewModel) }
        .retroMessageBox(
            "Discard this scan?",
            isPresented: $confirmingCancel,
            kind: .warning,
            message: discardMessage,
            actions: [
                RetroMessageBoxAction("Discard", role: .destructive) { viewModel.cancel() },
                RetroMessageBoxAction("Keep Scanning", role: .cancel),
            ]
        )
    }

    private var discardMessage: String {
        viewModel.capturedRoomCount == 1
            ? "The room scanned so far will be discarded."
            : "The \(viewModel.capturedRoomCount) rooms scanned so far will be discarded."
    }

    /// Minimum touch target, kept for callers that reference it.
    static let minimumTarget: CGFloat = RetroMetrics.minimumHitTarget
}

// MARK: Announcements

/// Posts the VoiceOver announcements. Zero size, so it only observes.
private struct RoomCaptureAnnouncer: View {
    let viewModel: RoomCaptureViewModel

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            // VoiceOver focus doesn't follow the new guidance, so announce each phase change.
            // Merging and saving are announced by the screen (the overlay is gone then).
            .onChange(of: viewModel.phase) { _, _ in
                guard viewModel.isShowingCaptureView else { return }
                AccessibilityNotification.Announcement(announcement).post()
            }
            // The view model holds each instruction for at least a second and throttles the
            // announcements, so VoiceOver is not flooded while the user walks.
            .onChange(of: viewModel.scanningInstruction) { _, _ in
                guard let message = viewModel.nextInstructionAnnouncement() else { return }
                AccessibilityNotification.Announcement(message).post()
            }
    }

    private var announcement: String {
        switch viewModel.phase {
        case .roomCaptured:
            "\(viewModel.roomCapturedTitle). \(viewModel.instruction)"
        default:
            viewModel.instruction
        }
    }
}

// MARK: Top bar

private struct RoomCaptureTopBar: View {
    let viewModel: RoomCaptureViewModel
    @Binding var confirmingCancel: Bool

    var body: some View {
        // Side by side normally; stacked when the room label doesn't fit next to Cancel.
        ViewThatFits(in: .horizontal) {
            HStack {
                cancelButton
                Spacer()
                RoomCaptureRoomBadge(viewModel: viewModel)
            }
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                cancelButton
                RoomCaptureRoomBadge(viewModel: viewModel)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var cancelButton: some View {
        Button("Cancel") {
            if viewModel.hasCapturedRooms {
                confirmingCancel = true
            } else {
                viewModel.cancel()
            }
        }
        .accessibilityLabel("Cancel room scan")
        .accessibilityHint(viewModel.hasCapturedRooms ? "Asks before discarding the scanned rooms." : "Closes without saving.")
        .buttonStyle(.retro)
    }
}

private struct RoomCaptureRoomBadge: View {
    let viewModel: RoomCaptureViewModel

    var body: some View {
        if viewModel.phase == .capturing || viewModel.phase == .processing || viewModel.isInterrupted {
            CaptureBadge {
                Text("Room \(viewModel.roomNumber)")
                    .font(.retroCaption)
            }
            .accessibilityLabel("Scanning room \(viewModel.roomNumber)")
        }
    }
}

// MARK: Instruction banner

/// RoomPlan's live instruction: one line at normal text sizes, black on the tooltip yellow
/// with a border, which stays readable over any camera image. The slot keeps its height
/// while empty, so the camera view does not jump.
private struct RoomCaptureInstructionBanner: View {
    let viewModel: RoomCaptureViewModel

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if viewModel.phase == .capturing {
            let message = viewModel.scanningInstructionMessage
            Text(message ?? " ")
                .font(.retroTitle)
                .foregroundStyle(RetroColor.text)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, RetroMetrics.screenMargin)
                .padding(.vertical, RetroMetrics.groupPadding)
                .background(RetroColor.tooltip)
                .border(RetroColor.darkShadow, width: RetroMetrics.lineWidth)
                .padding(.top, RetroMetrics.spacingLarge)
                .opacity(message == nil ? 0 : 1)
                .accessibilityHidden(message == nil)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

// MARK: Bottom panel

private struct RoomCapturePanelContent: View {
    let viewModel: RoomCaptureViewModel

    var body: some View {
        switch viewModel.phase {
        case .capturing:
            RoomCaptureScanningPanel(viewModel: viewModel)
        case .processing:
            ProgressView {
                Text(viewModel.instruction)
                    .font(.retroCaption)
            }
            .progressViewStyle(.retro)
        case .roomCaptured:
            RoomCaptureCapturedPrompt(viewModel: viewModel)
        case .roomFailed:
            RoomCaptureFailedPrompt(viewModel: viewModel)
        case .interrupted:
            RoomCaptureInterruptedPrompt(viewModel: viewModel)
        default:
            EmptyView()
        }
    }
}

private struct RoomCaptureScanningPanel: View {
    let viewModel: RoomCaptureViewModel

    var body: some View {
        Text(viewModel.instruction)
            .font(.retroCaption)
            .multilineTextAlignment(.center)
        RoomCaptureLiveDetails(viewModel: viewModel)
        Button("Done") { viewModel.finishRoom() }
            .accessibilityLabel("Done with room \(viewModel.roomNumber)")
            .accessibilityHint("Stops scanning and processes this room.")
            .buttonStyle(.retro(.defaultAction, fillsWidth: true))
    }
}

/// Counts found so far and, before the first wall, the scanning tips.
private struct RoomCaptureLiveDetails: View {
    let viewModel: RoomCaptureViewModel

    var body: some View {
        if let summary = viewModel.liveSummaryText {
            Label(summary, systemImage: "square.split.bottomrightquarter")
                .font(.retroCaption)
                .accessibilityLabel("Found so far: \(summary)")
        }
        if let tips = viewModel.tipsText {
            Text(tips)
                .font(.retroSmall)
                .multilineTextAlignment(.center)
        }
    }
}

private struct RoomCaptureFinishButton: View {
    let viewModel: RoomCaptureViewModel
    let isDefault: Bool

    var body: some View {
        Button("Finish") { viewModel.finish() }
            .accessibilityLabel(viewModel.capturedRoomCount == 1 ? "Finish and save the room" : "Finish and save \(viewModel.capturedRoomCount) rooms")
            .buttonStyle(.retro(isDefault ? .defaultAction : .normal, fillsWidth: true))
    }
}

private struct RoomCaptureInterruptedPrompt: View {
    let viewModel: RoomCaptureViewModel

    var body: some View {
        VStack(spacing: RetroMetrics.spacing) {
            Label(viewModel.instruction, systemImage: "pause.circle.fill")
                .font(.retroCaption)
                .multilineTextAlignment(.center)
                .accessibilityElement(children: .combine)
            if let summary = viewModel.liveSummaryText {
                Text("Found so far: \(summary)")
                    .font(.retroBody)
            }
            CaptureButtonRow {
                Button("Continue") { viewModel.continueScanning() }
                    .accessibilityHint("Continues scanning room \(viewModel.roomNumber).")
                    .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                if viewModel.canFinish {
                    RoomCaptureFinishButton(viewModel: viewModel, isDefault: false)
                }
            }
        }
    }
}

private struct RoomCaptureCapturedPrompt: View {
    let viewModel: RoomCaptureViewModel

    var body: some View {
        VStack(spacing: RetroMetrics.spacing) {
            Label(viewModel.roomCapturedTitle, systemImage: "checkmark.circle.fill")
                .font(.retroTitle)
                .accessibilityAddTraits(.isHeader)
            Text(viewModel.instruction)
                .font(.retroBody)
                .multilineTextAlignment(.center)
            CaptureButtonRow {
                Button("Add Another Room") { viewModel.addAnotherRoom() }
                    .accessibilityHint("Walk into the next room, then scan it.")
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                RoomCaptureFinishButton(viewModel: viewModel, isDefault: true)
            }
        }
    }
}

private struct RoomCaptureFailedPrompt: View {
    let viewModel: RoomCaptureViewModel

    var body: some View {
        VStack(spacing: RetroMetrics.spacing) {
            // The icon's shape (warning triangle) and the text carry the state, not colour.
            Label(viewModel.instruction, systemImage: "exclamationmark.triangle.fill")
                .font(.retroCaption)
                .multilineTextAlignment(.center)
                .accessibilityElement(children: .combine)
            CaptureButtonRow {
                // The accessible name is the visible text (Voice Control: "Tap Try Again");
                // the room number goes into the hint.
                Button("Try Again") { viewModel.retryRoom() }
                    .accessibilityHint("Scans room \(viewModel.roomNumber) again.")
                    .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                if viewModel.canFinish {
                    RoomCaptureFinishButton(viewModel: viewModel, isDefault: false)
                }
            }
        }
    }
}

// MARK: Previews

#if DEBUG
/// Stand-in controller so the overlay previews without RoomPlan.
@MainActor
private final class RoomPreviewCaptureController: RoomCaptureControlling {
    private(set) var capturedRoomCount = 0
    private var continuation: AsyncStream<RoomCaptureEvent>.Continuation?

    func events() -> AsyncStream<RoomCaptureEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: RoomCaptureEvent.self)
        self.continuation = continuation
        return stream
    }

    func startRoom() throws {}
    func finishRoom() {}
    func resumeRoom() throws {}

    func exportStructure(toScanFolder folder: URL) async throws -> CapturedStructureDTO {
        CapturedStructureDTO()
    }

    func cancel() {
        continuation?.finish()
    }

    func send(_ event: RoomCaptureEvent) {
        if case .roomCaptured = event {
            capturedRoomCount += 1
        }
        continuation?.yield(event)
    }

    /// A started view model, optionally after the given events.
    static func makeViewModel(events: [RoomCaptureEvent] = []) -> RoomCaptureViewModel {
        let controller = RoomPreviewCaptureController()
        let viewModel = RoomCaptureViewModel(
            controller: controller,
            store: AppDependencies.preview().scanStore,
            floorPlanStore: FloorPlanFileStore()
        )
        viewModel.start()
        for event in events {
            controller.send(event)
        }
        return viewModel
    }
}

#Preview("Scanning") {
    RoomCaptureOverlay(viewModel: RoomPreviewCaptureController.makeViewModel())
        .background(Color.gray)
}

#Preview("Room captured") {
    RoomCaptureOverlay(
        viewModel: RoomPreviewCaptureController.makeViewModel(events: [
            .roomCaptured(RoomCaptureSummary(wallCount: 4, doorCount: 1, windowCount: 2, openingCount: 0, objectCount: 3)),
        ])
    )
    .background(Color.gray)
}

#Preview("Scanning with instruction") {
    RoomCaptureOverlay(
        viewModel: RoomPreviewCaptureController.makeViewModel(events: [
            .instructionChanged(.moveAwayFromWall),
            .liveSummaryChanged(RoomCaptureSummary(wallCount: 3, doorCount: 1, windowCount: 1, openingCount: 0, objectCount: 0)),
        ])
    )
    .background(Color.gray)
}

#Preview("Paused") {
    RoomCaptureOverlay(
        viewModel: RoomPreviewCaptureController.makeViewModel(events: [.interrupted(reason: .appInBackground)])
    )
    .background(Color.gray)
}

#Preview("Room failed") {
    RoomCaptureOverlay(
        viewModel: RoomPreviewCaptureController.makeViewModel(events: [.roomFailed("Tracking was lost. Move more slowly.")])
    )
    .background(Color.gray)
}
#endif
