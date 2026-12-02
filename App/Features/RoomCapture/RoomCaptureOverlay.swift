import Accessibility
import SwiftUI
import ScanSpaceKit

/// Controls drawn on top of the RoomPlan camera view. Uses only the Kit view model, so it
/// compiles (and previews) without RoomPlan.
///
/// Shown while `viewModel.isShowingCaptureView`: scanning (with RoomPlan's live
/// instruction at the top, the counts found so far and tips before the first wall),
/// paused, processing, "room captured" and "room failed". Merging, saving and the
/// failure alert belong to `RoomCaptureScreen`.
struct RoomCaptureOverlay: View {
    let viewModel: RoomCaptureViewModel

    @State private var confirmingCancel = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            topBar
            instructionBanner
            Spacer(minLength: 12)
            bottomPanel
        }
        .padding()
        .confirmationDialog("Discard this scan?", isPresented: $confirmingCancel, titleVisibility: .visible) {
            Button("Discard scan", role: .destructive) { viewModel.cancel() }
            Button("Keep scanning", role: .cancel) {}
        } message: {
            Text(discardMessage)
        }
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

    private var discardMessage: String {
        viewModel.capturedRoomCount == 1
            ? "The room scanned so far will be discarded."
            : "The \(viewModel.capturedRoomCount) rooms scanned so far will be discarded."
    }

    private var announcement: String {
        switch viewModel.phase {
        case .roomCaptured:
            "\(viewModel.roomCapturedTitle). \(viewModel.instruction)"
        default:
            viewModel.instruction
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        // Side by side normally; stacked when the room label doesn't fit next to Cancel.
        ViewThatFits(in: .horizontal) {
            HStack {
                cancelButton
                Spacer()
                roomBadge
            }
            VStack(alignment: .leading, spacing: 8) {
                cancelButton
                roomBadge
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
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .frame(minWidth: Self.minimumTarget, minHeight: Self.minimumTarget)
        .tint(.white)
        // Solid backing so the label stays readable over any camera image.
        .background(Self.panelBackground, in: Capsule())
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var roomBadge: some View {
        if viewModel.phase == .capturing || viewModel.phase == .processing || viewModel.isInterrupted {
            Text("Room \(viewModel.roomNumber)")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Self.panelBackground, in: Capsule())
                .environment(\.colorScheme, .dark)
                .accessibilityLabel("Scanning room \(viewModel.roomNumber)")
        }
    }

    // MARK: Instruction banner

    /// RoomPlan's live instruction: large, high contrast, one line at normal text sizes.
    /// The slot keeps its height while empty, so the camera view does not jump.
    @ViewBuilder
    private var instructionBanner: some View {
        if viewModel.phase == .capturing {
            let message = viewModel.scanningInstructionMessage
            Text(message ?? " ")
                .font(.title3.weight(.bold))
                .foregroundStyle(.black)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                // Black on yellow stays readable over any camera image.
                .background(Color.yellow, in: RoundedRectangle(cornerRadius: 14))
                .padding(.top, 12)
                .opacity(message == nil ? 0 : 1)
                .accessibilityHidden(message == nil)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    // MARK: Bottom panel

    private var bottomPanel: some View {
        // At accessibility text sizes the panel can be taller than the screen; scroll then.
        ViewThatFits(in: .vertical) {
            panelContent
            ScrollView {
                panelContent
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        // A solid dark panel instead of a material: the camera feed behind it can be any
        // brightness, and the white text needs a stable contrast (same as Object Capture).
        .background(Self.panelBackground, in: RoundedRectangle(cornerRadius: 20))
        .environment(\.colorScheme, .dark)
    }

    private var panelContent: some View {
        VStack(spacing: 12) {
            switch viewModel.phase {
            case .capturing:
                guidance
                liveDetails
                Button("Done") { viewModel.finishRoom() }
                    .accessibilityLabel("Done with room \(viewModel.roomNumber)")
                    .accessibilityHint("Stops scanning and processes this room.")
                    .modifier(RoomCapturePrimaryButton())
            case .processing:
                ProgressView {
                    Text(viewModel.instruction)
                        .font(.headline)
                }
                .tint(.white)
            case .roomCaptured:
                roomCapturedPrompt
            case .roomFailed:
                roomFailedPrompt
            case .interrupted:
                interruptedPrompt
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
    }

    private static let panelBackground = Color.black.opacity(0.9)
    /// Apple's minimum touch target.
    static let minimumTarget: CGFloat = 44

    private var guidance: some View {
        Text(viewModel.instruction)
            .font(.headline)
            .multilineTextAlignment(.center)
    }

    /// Counts found so far and, before the first wall, the scanning tips.
    @ViewBuilder
    private var liveDetails: some View {
        if let summary = viewModel.liveSummaryText {
            Label(summary, systemImage: "square.split.bottomrightquarter")
                .font(.subheadline.weight(.semibold))
                .accessibilityLabel("Found so far: \(summary)")
        }
        if let tips = viewModel.tipsText {
            Text(tips)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
        }
    }

    private var interruptedPrompt: some View {
        VStack(spacing: 12) {
            Label {
                Text(viewModel.instruction)
                    .multilineTextAlignment(.center)
            } icon: {
                Image(systemName: "pause.circle.fill")
                    .foregroundStyle(.yellow)
            }
            .font(.headline)
            .accessibilityElement(children: .combine)
            if let summary = viewModel.liveSummaryText {
                Text("Found so far: \(summary)")
                    .font(.subheadline)
            }
            buttonRow {
                Button("Continue") { viewModel.continueScanning() }
                    .accessibilityHint("Continues scanning room \(viewModel.roomNumber).")
                    .modifier(RoomCapturePrimaryButton())
                if viewModel.canFinish {
                    finishButton(prominent: false)
                }
            }
        }
    }

    private var roomCapturedPrompt: some View {
        VStack(spacing: 12) {
            Label(viewModel.roomCapturedTitle, systemImage: "checkmark.circle.fill")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(viewModel.instruction)
                .font(.subheadline)
                .multilineTextAlignment(.center)
            buttonRow {
                Button("Add another room") { viewModel.addAnotherRoom() }
                    .accessibilityHint("Walk into the next room, then scan it.")
                    .modifier(RoomCaptureSecondaryButton())
                finishButton(prominent: true)
            }
        }
    }

    private var roomFailedPrompt: some View {
        VStack(spacing: 12) {
            // Red on dark fails contrast for text; keep the colour on the icon only.
            Label {
                Text(viewModel.instruction)
                    .multilineTextAlignment(.center)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
            }
            .font(.headline)
            .accessibilityElement(children: .combine)
            buttonRow {
                // The accessible name is the visible text (Voice Control: "Tap Try again");
                // the room number goes into the hint.
                Button("Try again") { viewModel.retryRoom() }
                    .accessibilityHint("Scans room \(viewModel.roomNumber) again.")
                    .modifier(RoomCapturePrimaryButton())
                if viewModel.canFinish {
                    finishButton(prominent: false)
                }
            }
        }
    }

    private func finishButton(prominent: Bool) -> some View {
        Button("Finish") { viewModel.finish() }
            .accessibilityLabel(viewModel.capturedRoomCount == 1 ? "Finish and save the room" : "Finish and save \(viewModel.capturedRoomCount) rooms")
            .modifier(RoomCaptureButtonStyle(prominent: prominent))
    }

    /// Side by side normally; stacked at accessibility text sizes so the labels fit.
    private func buttonRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout(content)
    }
}

// MARK: Button styles

private struct RoomCaptureButtonStyle: ViewModifier {
    let prominent: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if prominent {
            content.modifier(RoomCapturePrimaryButton())
        } else {
            content.modifier(RoomCaptureSecondaryButton())
        }
    }
}

private struct RoomCapturePrimaryButton: ViewModifier {
    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .frame(minWidth: RoomCaptureOverlay.minimumTarget, minHeight: RoomCaptureOverlay.minimumTarget)
    }
}

private struct RoomCaptureSecondaryButton: ViewModifier {
    func body(content: Content) -> some View {
        content
            .buttonStyle(.bordered)
            .controlSize(.large)
            .frame(minWidth: RoomCaptureOverlay.minimumTarget, minHeight: RoomCaptureOverlay.minimumTarget)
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
