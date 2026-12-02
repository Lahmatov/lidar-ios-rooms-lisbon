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
            Spacer(minLength: 12)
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
        // Phases without the overlay (finishing, completed) are announced by the screen.
        .onChange(of: viewModel.phase) { _, _ in
            guard viewModel.isShowingCaptureView else { return }
            AccessibilityNotification.Announcement(viewModel.instruction).post()
        }
        .onChange(of: viewModel.errorMessage) { _, message in
            guard let message else { return }
            AccessibilityNotification.Announcement(message).post()
        }
        // The view model holds each hint for at least a second; announcements are
        // de-duplicated and throttled there too, so VoiceOver is not flooded.
        .onChange(of: viewModel.primaryHint) { _, _ in
            guard let message = viewModel.nextHintAnnouncement() else { return }
            AccessibilityNotification.Announcement(message).post()
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        // Side by side normally; stacked when the pass label doesn't fit next to Cancel.
        ViewThatFits(in: .horizontal) {
            HStack {
                cancelButton
                Spacer()
                passBadge
            }
            VStack(alignment: .leading, spacing: 8) {
                cancelButton
                passBadge
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var cancelButton: some View {
        Button("Cancel") {
            if viewModel.hasCapturedImages {
                confirmingCancel = true
            } else {
                viewModel.cancel()
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(.white)
        // Solid backing so the label stays readable over any camera image.
        .background(Self.panelBackground, in: Capsule())
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var passBadge: some View {
        if viewModel.phase == .capturing || viewModel.phase == .passCompleted {
            VStack(alignment: .trailing, spacing: 2) {
                // The photo count is the main progress signal while circling the object.
                Text(viewModel.imageCountText)
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                Text(viewModel.passLabel)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Self.panelBackground, in: RoundedRectangle(cornerRadius: 14))
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .combine)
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
        // brightness, and the white and yellow text needs a stable contrast.
        .background(Self.panelBackground, in: RoundedRectangle(cornerRadius: 20))
        .environment(\.colorScheme, .dark)
    }

    private var panelContent: some View {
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
    }

    private static let panelBackground = Color.black.opacity(0.9)

    private var guidance: some View {
        VStack(spacing: 6) {
            if viewModel.phase == .starting {
                ProgressView()
                    .tint(.white)
            }
            Text(viewModel.instruction)
                .font(.headline)
                .multilineTextAlignment(.center)
            hintSlot
            if viewModel.phase == .capturing {
                Text(viewModel.coverageText)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
            }
            if let error = viewModel.errorMessage {
                // Red on dark fails contrast for text; keep the colour on the icon only.
                Label {
                    Text(error)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                } icon: {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                }
                .font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// One fixed place for the live hint. The slot keeps its height while empty, so the
    /// panel does not jump when a hint comes or goes.
    @ViewBuilder
    private var hintSlot: some View {
        let hint = viewModel.primaryHint
        Label {
            Text(hint?.message ?? " ")
                .multilineTextAlignment(.center)
        } icon: {
            Image(systemName: hint?.isWarning == false ? "info.circle.fill" : "exclamationmark.triangle.fill")
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(hint?.isWarning == false ? Color.white : Color.yellow)
        .opacity(hint == nil ? 0 : 1)
        .accessibilityHidden(hint == nil)
    }

    /// "Only 12 photos so far…" next to Finish; Finish stays enabled.
    @ViewBuilder
    private var finishWarning: some View {
        if let warning = viewModel.finishWarning {
            Label(warning, systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
        }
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
            finishWarning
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
                .accessibilityAddTraits(.isHeader)
            Text(viewModel.passPromptMessage)
                .font(.subheadline)
                .multilineTextAlignment(.center)
            Text(viewModel.imageCountText)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            if viewModel.flipNotRecommended && viewModel.canBeginAnotherPass {
                Label(viewModel.flipNotRecommendedHint, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
            }
            if viewModel.canBeginAnotherPass {
                Button("Flip object") { viewModel.flipAndContinue() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                Button("Continue without flipping") { viewModel.continueWithoutFlip() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }
            finishWarning
            if viewModel.canBeginAnotherPass {
                Button("Finish") { viewModel.finish() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            } else {
                Button("Finish") { viewModel.finish() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }
}
