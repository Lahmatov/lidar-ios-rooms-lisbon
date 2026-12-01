import Accessibility
import SwiftUI
import ScanSpaceKit

/// Controls drawn on top of `ObjectCaptureView`. Uses only the Kit view model, so it
/// compiles (and previews) without RealityKit.
struct ObjectCaptureOverlay: View {
    let viewModel: ObjectCaptureViewModel

    @State private var confirmingCancel = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Spacer()
            bottomPanel
        }
        .padding()
        .confirmationDialog("Discard this scan?", isPresented: $confirmingCancel, titleVisibility: .visible) {
            Button("Discard scan", role: .destructive) { viewModel.cancel() }
            Button("Keep scanning", role: .cancel) {}
        } message: {
            Text("The photos taken so far will be deleted.")
        }
        // VoiceOver focus doesn't follow the new guidance, so announce each phase change.
        .onChange(of: viewModel.phase) { _, _ in
            AccessibilityNotification.Announcement(viewModel.instruction).post()
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack {
            Button("Cancel") {
                if viewModel.hasCapturedImages {
                    confirmingCancel = true
                } else {
                    viewModel.cancel()
                }
            }
            .buttonStyle(.bordered)

            Spacer()

            if viewModel.phase == .capturing || viewModel.phase == .passCompleted {
                Text(viewModel.passLabel)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Self.panelBackground, in: Capsule())
                    .environment(\.colorScheme, .dark)
            }
        }
    }

    // MARK: Bottom panel

    @ViewBuilder
    private var bottomPanel: some View {
        VStack(spacing: 12) {
            if viewModel.phase == .passCompleted {
                passPrompt
            } else {
                guidance
                controls
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
        // A solid dark panel instead of a material: the camera feed behind it can be any
        // brightness, and the white, yellow and red text needs a stable contrast.
        .background(Self.panelBackground, in: RoundedRectangle(cornerRadius: 20))
        .environment(\.colorScheme, .dark)
    }

    private static let panelBackground = Color.black.opacity(0.75)

    private var guidance: some View {
        VStack(spacing: 6) {
            Text(viewModel.instruction)
                .font(.headline)
                .multilineTextAlignment(.center)
            ForEach(viewModel.feedbackMessages, id: \.self) { message in
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.yellow)
            }
            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var controls: some View {
        switch viewModel.phase {
        case .ready:
            Button("Continue") { viewModel.startDetecting() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        case .detecting:
            // Side by side normally; stacked at accessibility text sizes so the labels fit.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 12))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Button("Reset box") { viewModel.resetDetection() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                Button("Start capture") { viewModel.startCapturing() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        case .capturing:
            Button("Finish") { viewModel.finish() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        default:
            EmptyView()
        }
    }

    private var passPrompt: some View {
        VStack(spacing: 12) {
            Text(viewModel.passPromptTitle)
                .font(.title3.weight(.semibold))
            Text(viewModel.passPromptMessage)
                .font(.subheadline)
                .multilineTextAlignment(.center)
            if viewModel.flipNotRecommended && viewModel.canBeginAnotherPass {
                Label(viewModel.flipNotRecommendedHint, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if viewModel.canBeginAnotherPass {
                Button("Flip object") { viewModel.flipAndContinue() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                Button("Continue without flipping") { viewModel.continueWithoutFlip() }
                    .buttonStyle(.bordered)
            }
            if viewModel.canBeginAnotherPass {
                Button("Finish") { viewModel.finish() }
                    .buttonStyle(.bordered)
            } else {
                Button("Finish") { viewModel.finish() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }
}
