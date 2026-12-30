import Accessibility
import SwiftUI
import ScanSpaceKit

/// Controls drawn on top of `ObjectCaptureView`. Uses only the Kit view model, so it
/// compiles (and previews) without RealityKit.
///
/// Phase 7: nothing here changes per camera frame. Photo count, coverage and hints come from
/// the view model's already throttled properties, and every part is its own small view that
/// reads only what it shows, so a new hint does not re-evaluate the buttons. Panels are
/// opaque (grey with black text, tooltip yellow for hints); there are no animations.
struct ObjectCaptureOverlay: View {
    let viewModel: ObjectCaptureViewModel

    @State private var confirmingCancel = false

    var body: some View {
        VStack(spacing: 0) {
            ObjectCaptureTopBar(viewModel: viewModel, confirmingCancel: $confirmingCancel)
            Spacer(minLength: RetroMetrics.spacingLarge)
            CaptureBottomPanel {
                ObjectCapturePanelContent(viewModel: viewModel)
            }
        }
        // Inside the safe area: clear of the Dynamic Island and the home indicator.
        .padding(RetroMetrics.screenMargin)
        .background { ObjectCaptureAnnouncer(viewModel: viewModel) }
        // No photos are taken behind the box: the user may already be putting the object away.
        .onChange(of: confirmingCancel) { _, isShown in viewModel.setDiscardPromptShown(isShown) }
        .retroMessageBox(
            "Discard this scan?",
            isPresented: $confirmingCancel,
            kind: .warning,
            message: "The photos taken so far will be deleted.",
            actions: [
                RetroMessageBoxAction("Discard", role: .destructive) { viewModel.cancel() },
                RetroMessageBoxAction("Keep Scanning", role: .cancel),
            ]
        )
    }
}

// MARK: Announcements

/// Posts the VoiceOver announcements. Zero size, so it only observes.
private struct ObjectCaptureAnnouncer: View {
    let viewModel: ObjectCaptureViewModel

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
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
}

// MARK: Top bar

private struct ObjectCaptureTopBar: View {
    let viewModel: ObjectCaptureViewModel
    @Binding var confirmingCancel: Bool

    var body: some View {
        // Side by side normally; stacked when the pass label doesn't fit next to Cancel.
        ViewThatFits(in: .horizontal) {
            HStack {
                cancelButton
                Spacer()
                ObjectCapturePassBadge(viewModel: viewModel)
            }
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                cancelButton
                ObjectCapturePassBadge(viewModel: viewModel)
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
        .buttonStyle(.retro)
    }
}

/// Photo count and pass label; the count is the main progress signal while circling the object.
private struct ObjectCapturePassBadge: View {
    let viewModel: ObjectCaptureViewModel

    var body: some View {
        if viewModel.phase == .capturing || viewModel.phase == .passCompleted {
            CaptureBadge {
                VStack(alignment: .trailing, spacing: RetroMetrics.spacingTight) {
                    Text(viewModel.imageCountText)
                        .font(.retroCaption)
                        .monospacedDigit()
                    Text(viewModel.passLabel)
                        .font(.retroSmall)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

// MARK: Bottom panel

private struct ObjectCapturePanelContent: View {
    let viewModel: ObjectCaptureViewModel

    var body: some View {
        if viewModel.phase == .passCompleted {
            ObjectCapturePassPrompt(viewModel: viewModel)
        } else if viewModel.phase == .capturing {
            ObjectCaptureLiveRow(viewModel: viewModel)
        } else {
            ObjectCaptureGuidance(viewModel: viewModel)
            ObjectCaptureControls(viewModel: viewModel)
        }
    }
}

/// While photos are taken: the live hint next to Finish, and nothing else. Kept low, because
/// `ObjectCaptureView` draws its capture dial over the lower part of the camera view. The
/// badge at the top has the counts; the coverage advice is shown before the capture starts.
private struct ObjectCaptureLiveRow: View {
    let viewModel: ObjectCaptureViewModel

    var body: some View {
        CaptureButtonRow {
            ObjectCaptureHintSlot(viewModel: viewModel)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Finish") { viewModel.finish() }
                .buttonStyle(.retro(.defaultAction))
        }
    }
}

private struct ObjectCaptureGuidance: View {
    let viewModel: ObjectCaptureViewModel

    var body: some View {
        VStack(spacing: RetroMetrics.spacingSmall) {
            if viewModel.phase == .starting {
                ProgressView()
                    .progressViewStyle(.retro)
            }
            Text(viewModel.instruction)
                .font(.retroCaption)
                .multilineTextAlignment(.center)
            ObjectCaptureHintSlot(viewModel: viewModel)
            if viewModel.phase == .detecting {
                Text(viewModel.coverageText)
                    .font(.retroSmall)
                    .multilineTextAlignment(.center)
            }
            if let error = viewModel.errorMessage {
                // Severity is the icon's shape and the VoiceOver label, not the colour.
                HStack(alignment: .top, spacing: RetroMetrics.spacing) {
                    RetroMessageIcon(kind: .error)
                    Text(error)
                        .font(.retroBody)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One fixed place for the live hint. The slot keeps its height while empty, so the
/// panel does not jump when a hint comes or goes.
private struct ObjectCaptureHintSlot: View {
    let viewModel: ObjectCaptureViewModel

    var body: some View {
        let hint = viewModel.primaryHint
        // The icon's shape (warning triangle or info circle) tells the kind apart, not the colour.
        HStack(alignment: .top, spacing: RetroMetrics.spacingSmall) {
            Image(systemName: hint?.isWarning == false ? "info.circle.fill" : "exclamationmark.triangle.fill")
            Text(hint?.message ?? " ")
                .multilineTextAlignment(.leading)
        }
        .font(.retroSmall.weight(.semibold))
        .foregroundStyle(RetroColor.text)
        .padding(.horizontal, RetroMetrics.insetPadding)
        .padding(.vertical, RetroMetrics.spacingSmall)
        .background(RetroColor.tooltip)
        .border(RetroColor.darkShadow, width: RetroMetrics.lineWidth)
        .opacity(hint == nil ? 0 : 1)
        .accessibilityHidden(hint == nil)
    }
}

/// "Only 12 photos so far…" next to Finish; Finish stays enabled.
private struct ObjectCaptureFinishWarning: View {
    let viewModel: ObjectCaptureViewModel

    var body: some View {
        if let warning = viewModel.finishWarning {
            Label(warning, systemImage: "info.circle")
                .font(.retroSmall)
                .multilineTextAlignment(.center)
        }
    }
}

private struct ObjectCaptureControls: View {
    let viewModel: ObjectCaptureViewModel

    var body: some View {
        switch viewModel.phase {
        case .ready:
            Button("Continue") { viewModel.startDetecting() }
                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
        case .detecting:
            CaptureButtonRow {
                Button("Reset Box") { viewModel.resetDetection() }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                Button("Start Capture") { viewModel.startCapturing() }
                    .buttonStyle(.retro(.defaultAction, fillsWidth: true))
            }
        default:
            EmptyView()
        }
    }
}

private struct ObjectCapturePassPrompt: View {
    let viewModel: ObjectCaptureViewModel

    var body: some View {
        VStack(spacing: RetroMetrics.spacing) {
            Text(viewModel.passPromptTitle)
                .font(.retroTitle)
                .accessibilityAddTraits(.isHeader)
            Text(viewModel.passPromptMessage)
                .font(.retroBody)
                .multilineTextAlignment(.center)
            Text(viewModel.imageCountText)
                .font(.retroCaption)
                .monospacedDigit()
            if viewModel.flipNotRecommended && viewModel.canBeginAnotherPass {
                Label(viewModel.flipNotRecommendedHint, systemImage: "info.circle")
                    .font(.retroSmall)
            }
            if viewModel.canBeginAnotherPass {
                Button("Flip Object") { viewModel.flipAndContinue() }
                    .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                Button("Continue Without Flipping") { viewModel.continueWithoutFlip() }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
            }
            ObjectCaptureFinishWarning(viewModel: viewModel)
            Button("Finish") { viewModel.finish() }
                .buttonStyle(.retro(viewModel.canBeginAnotherPass ? .normal : .defaultAction, fillsWidth: true))
        }
    }
}
